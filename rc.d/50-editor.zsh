# Editor configuration
# Sets up editor preferences based on environment

# Use Code if local (with -w to wait), neovim if remote
if [[ -z "$SSH_CONNECTION" ]] && (( ${+commands[code]} )); then
    export EDITOR="code -w"
    export VISUAL="code -w"
else
    export EDITOR="nvim"
    export VISUAL="nvim"
fi
