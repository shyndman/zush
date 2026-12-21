# Atuin shell history and threads integration
# Loads after 80-fzf.zsh so Atuin owns Ctrl+R (history search) and Ctrl+T (thread resume)

_zush_has_line_editor || return 0
(( ${+commands[atuin]} )) || return 0

if [[ -n "${ATUIN_NOBIND:-}" ]]; then
    eval "$(atuin init zsh)"
else
    zush_cached_eval atuin 'atuin init zsh' \
        "${commands[atuin]}" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/atuin/config.toml"
    [[ "$(bindkey -M emacs '^r' 2>/dev/null)" == *atuin-search ]] && \
        bindkey -M vicmd '^r' atuin-search-vicmd
fi
