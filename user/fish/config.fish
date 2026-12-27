source /usr/share/cachyos-fish-config/cachyos-config.fish

# disable fastfetch greeting
function fish_greeting
end

mise activate fish | source

function detach
    $argv &>/dev/null & disown
end

function bash-source
    exec bash -c "source $argv; exec fish"
end

function new
    detach foot -D "$PWD"
end

function ex
    detach luciole "$PWD"
end
