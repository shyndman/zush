# Atuin shell history and threads integration
# Loads after 80-fzf.zsh so Atuin owns Ctrl+R (history search) and Ctrl+T (thread resume)

_zush_has_line_editor || return 0
(( ${+commands[atuin]} )) || return 0

zush_cached_eval atuin 'atuin init zsh' \
    "${commands[atuin]}" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/atuin/config.toml"
