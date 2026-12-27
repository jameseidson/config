source /usr/share/cachyos-fish-config/cachyos-config.fish

# overwrite greeting
# potentially disabling fastfetch
#function fish_greeting
#    # smth smth
#end
mise activate fish | source

function detach
    $argv &>/dev/null & disown
end

function bash-source
    exec bash -c "source $argv; exec fish"
end

alias ex='detach luciole'
