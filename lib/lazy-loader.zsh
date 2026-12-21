#!/usr/bin/env zsh
# Zush Lazy Loader - High-performance lazy loading with environment caching

# --- Environment Caching ---

# Function: _zush_apply_cached_env
# Applies a tool's cached environment from disk
# Parameters:
#   $1: tool - name of the tool whose cached environment to apply
# Returns: 0 on success, 1 if no cache exists
_zush_apply_cached_env() {
    local tool=$1
    local cache_file="${ZUSH_CACHE_DIR}/${tool}-env"
    [[ -f $cache_file ]] || { zush_debug "No cached environment for $tool"; return 1; }
    zush_debug "Applying cached environment for $tool"
    source "$cache_file"
}

# Function: _zush_do_tool_initialization
# Captures and caches environment changes after a tool is initialized
# Parameters:
#   $1: tool - name of the tool being initialized
#   $2: init_command - command to execute for initialization
#   $3: warn_on_no_changes - whether to warn if no environment changes detected (default: 1)
# Returns: 0 on success, 1 on initialization failure
_zush_do_tool_initialization() {
    local tool=$1
    local init_command=$2
    local warn_on_no_changes=${3:-1}

    zush_debug "Initializing environment for $tool"
    local _baseline_path=$PATH
    local _baseline_fpath=$FPATH
    local _baseline_env_file=$(mktemp)
    printenv | sort > "$_baseline_env_file"

    # Initialize the tool
    if ! eval "$init_command"; then
        zush_error "Failed to initialize $tool: eval command returned non-zero status"
        rm -f "$_baseline_env_file"
        return 1
    fi

    # Check for environment changes
    local _new_env_file=$(mktemp)
    printenv | sort > "$_new_env_file"
    local has_changes=0
    [[ $PATH != $_baseline_path ]] && has_changes=1
    [[ $FPATH != $_baseline_fpath ]] && has_changes=1
    [[ $(comm -13 "$_baseline_env_file" "$_new_env_file" | wc -l) -gt 0 ]] && has_changes=1

    if [[ $has_changes -eq 0 && $warn_on_no_changes -eq 1 ]]; then
        zush_error "WARNING: Tool '$tool' initialization produced no environment changes!"
    fi

    # Cache environment changes in the background
    (
        local cache_file="${ZUSH_CACHE_DIR}/${tool}-env"
        {
            echo "# Zush environment cache for $tool, generated: $(date)"
            # Process PATH additions
            if [[ $PATH != $_baseline_path ]]; then
                echo '\n# PATH additions:'
                local IFS=:
                local -a old_paths=(${=_baseline_path}) new_paths=(${=PATH})
                for p in "${new_paths[@]}"; do
                    (( ${old_paths[(Ie)$p]} )) || printf 'path=(%q $path)\n' "$p"
                done
            fi
            # Process FPATH additions
            if [[ $FPATH != $_baseline_fpath ]]; then
                echo '\n# FPATH additions:'
                local IFS=:
                local -a old_fpaths=(${=_baseline_fpath}) new_fpaths=(${=FPATH})
                for f in "${new_fpaths[@]}"; do
                    (( ${old_fpaths[(Ie)$f]} )) || printf 'fpath=(%q $fpath)\n' "$f"
                done
            fi
            # Process new environment variables
            echo '\n# Environment variables:'
            comm -13 "$_baseline_env_file" "$_new_env_file" | while IFS= read -r line; do
                [[ $line =~ ^([^=]+)=(.*)$ ]] || continue
                local var=${match[1]} value=${match[2]}
                [[ $var == PATH || $var == FPATH || -z $var ]] && continue
                printf 'export %s=%q\n' "$var" "$value"
            done
        } > "$cache_file"
        zush_debug "Environment cached to $cache_file"
        rm -f "$_baseline_env_file" "$_new_env_file"
    ) &!
}

# --- Standard Lazy Loading ---

# Function: zush_lazy_load
# Registers commands for lazy loading with environment caching
# Parameters:
#   $1: tool - name used for cache files and debug output
#   $2: init_command - command to run for initialization
#   $@: commands - command names that trigger initialization
# Returns: 0 on success, 1 on parameter validation failure
zush_lazy_load() {
    local tool=$1
    local init_command=$2

    # Validate required parameters
    if [[ -z "$tool" ]]; then
        zush_error "zush_lazy_load: tool name is required (got: '$tool')"
        return 1
    fi

    if [[ -z "$init_command" ]]; then
        zush_error "zush_lazy_load: init command is required (got: '$init_command')"
        return 1
    fi

    shift 2
    local -a commands=("$@")

    # If no cache exists, initialize immediately and create the cache.
    if ! _zush_apply_cached_env "$tool"; then
        _zush_do_tool_initialization "$tool" "$init_command" 1
        return
    fi

    # If cache exists, create placeholder functions.
    local cmd
    for cmd in "${commands[@]}"; do
        eval "
        function $cmd() {
            zush_debug 'Lazy loading $tool via command: $cmd'
            local _cmd
            for _cmd in ${commands[*]}; do unfunction \"\$_cmd\" 2>/dev/null; done
            eval \"$init_command\" || {
                zush_error \"Failed to initialize $tool via lazy load\"
                return 1
            }
            \"\$0\" \"\$@\"
        }
        "
    done
}

# --- Eval-Cached Lazy Loading ---

# Function: zush_lazy_eval
# Registers commands for lazy loading with eval output caching
# Parameters:
#   $1: tool - name used for cache files and debug output
#   $2: command_to_execute - command whose output will be evaluated
#   $@: placeholders - command names that trigger initialization
# Returns: 0 on success, 1 on failure
zush_lazy_eval() {
    local tool=$1
    local command_to_execute=$2
    shift 2
    local -a placeholders=("$@")

    local eval_cache_dir="${ZUSH_CACHE_DIR}/eval"
    mkdir -p "$eval_cache_dir"
    local command_hash=$(echo -n "$command_to_execute" | md5sum | cut -d' ' -f1)
    local eval_cache_file="${eval_cache_dir}/${command_hash}"

    # If no environment cache exists, we need to create both caches now.
    if ! _zush_apply_cached_env "$tool"; then
        zush_debug "No environment cache for '$tool'. Generating all caches."
        if [[ ! -f "$eval_cache_file" ]]; then
            zush_debug "No eval cache for '$tool'. Executing command to create it."
            if ! eval "$command_to_execute" > "$eval_cache_file"; then
                zush_error "Failed to execute command for $tool eval cache"
                rm -f "$eval_cache_file"
                return 1
            fi
        fi
        # Now that the eval cache exists, use it to initialize the environment
        _zush_do_tool_initialization "$tool" "eval \"\$(<'$eval_cache_file')\"" 1
        return
    fi

    # If environment cache exists, create placeholder functions.
    local placeholder
    for placeholder in "${placeholders[@]}"; do
        eval "
        function $placeholder() {
            zush_debug 'Lazy loading eval for $tool via command: $placeholder'
            local _placeholder
            for _placeholder in ${placeholders[*]}; do unfunction \"\$_placeholder\" 2>/dev/null;
       done

            if [[ ! -f '$eval_cache_file' ]]; then
                zush_debug \"Cache miss for '$tool' eval, executing command.\"
                if ! eval \"$command_to_execute\" > '$eval_cache_file'; then
                    zush_error \"Failed to create eval cache for $tool\"
                    rm -f '$eval_cache_file'
                    return 1
                fi
            fi

            eval \"\$(<'$eval_cache_file')\"
            \"\$0\" \"\$@\"
        }
        "
    done
}

# --- Cached Eval ---

# Function: zush_cached_eval
# Caches the output of an initialization command under $ZUSH_CACHE_DIR/eval and
# sources it, regenerating whenever the cache is missing/empty or any dependency
# file is newer than the cache.
# Parameters:
#   $1: name - cache identifier (e.g. "atuin")
#   $2: command_to_execute - command whose stdout is valid zsh to source
#   $@: dep_files (optional) - files whose mtime invalidates the cache
# Returns: 0 on success, 1 on failure
zush_cached_eval() {
    local name=$1
    local command_to_execute=$2
    shift 2

    local eval_cache_dir="${ZUSH_CACHE_DIR}/eval"
    local cache_file="${eval_cache_dir}/${name}.zsh"
    local dep needs_rebuild=0

    if [[ ! -s "$cache_file" ]]; then
        needs_rebuild=1
    else
        for dep in "$@"; do
            [[ "$dep" -nt "$cache_file" ]] && { needs_rebuild=1; break; }
        done
    fi

    if (( needs_rebuild )); then
        zush_debug "Regenerating eval cache for '$name': $cache_file"
        mkdir -p "$eval_cache_dir"
        local tmp_file="${cache_file}.tmp.$$"
        if ! eval "$command_to_execute" > "$tmp_file" || [[ ! -s "$tmp_file" ]]; then
            zush_error "Failed to generate cached eval for $name"
            rm -f "$tmp_file"
            return 1
        fi
        if ! mv -f "$tmp_file" "$cache_file"; then
            zush_error "Failed to publish cached eval for $name"
            rm -f "$tmp_file"
            return 1
        fi
    else
        zush_debug "Using cached eval for '$name': $cache_file"
    fi

    source "$cache_file"
}

# --- Cache Management ---

# Function: _zush_lazy_clear
# Clears cached environment files for lazy-loaded tools
# Parameters:
#   $1: tool (optional) - name of tool to clear cache for; if omitted, clears all caches
# Returns: 0 on success
# Side effects: When clearing all caches, also clears eval caches via _zush_eval_clear
_zush_lazy_clear() {
    local tool=$1
    if [[ -n $tool ]]; then
        rm -f "${ZUSH_CACHE_DIR}/${tool}-env" && echo "Cleared cache for $tool"
    else
        rm -f "${ZUSH_CACHE_DIR}"/*-env(N) && echo "Cleared all lazy-load caches"
        _zush_eval_clear
    fi
}

# Function: _zush_lazy_refresh
# Clears a tool's cache so it will be regenerated on next use
# Parameters:
#   $1: tool - name of the tool whose cache to refresh (required)
# Returns: 0 on success, 1 if tool name not provided
_zush_lazy_refresh() {
    local tool=$1
    [[ -n $tool ]] || { echo "Usage: _zush_lazy_refresh <tool>"; return 1; }

    _zush_lazy_clear "$tool"
    echo "Cache cleared for $tool. It will be regenerated on next use."
}

# Function: _zush_lazy_status
# Displays all cached lazy-loaded tools with their cache timestamps
# Parameters: none
# Returns: 0 always
# Notes: Uses GNU stat with BSD fallback for cross-platform compatibility
_zush_lazy_status() {
    local cache_file tool cache_date
    local -a cache_files=("${ZUSH_CACHE_DIR}"/*-env(N))

    [[ ${#cache_files} -eq 0 ]] && { echo "No lazy-loaded tools cached"; return; }

    echo "Lazy-loaded tools:"
    for cache_file in "${cache_files[@]}"; do
        tool=${cache_file:t:r}
        tool=${tool%-env}

        if [[ -f $cache_file ]]; then
            # Try GNU stat first, fall back to BSD stat
            cache_date=$(stat -c '%y' "$cache_file" 2>/dev/null | cut -d' ' -f1-2 ||
                        stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$cache_file" 2>/dev/null)
            echo "  $tool: cached (${cache_date:-unknown date})"
        fi
    done
}

# Function: _zush_lazy_diff
# Displays the contents of a tool's cached environment file
# Parameters:
#   $1: tool - name of the tool whose cache to display (required)
# Returns: 0 on success, 1 if tool name not provided or cache doesn't exist
_zush_lazy_diff() {
    local tool=$1
    [[ -n $tool ]] || { echo "Usage: _zush_lazy_diff <tool>"; return 1; }

    local cache_file="${ZUSH_CACHE_DIR}/${tool}-env"
    [[ -f $cache_file ]] || { echo "No cached environment for $tool"; return 1; }

    echo "Environment diff for $tool:"
    echo "Cache file: $cache_file"
    echo
cat "$cache_file"
}

# Trigger eval cache maintenance once the lazy loader is available.
if (( ${+functions[_zush_check_cache_invalidation]} )); then
    _zush_check_cache_invalidation
fi
