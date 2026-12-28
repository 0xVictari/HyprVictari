#!/bin/bash
# Gestor de archivos segun la sesion y el theme (FILE_MANAGER de theme.sh):
#   file-manager.sh          abre el home (Super+E)
#   file-manager.sh --dbus   org.freedesktop.FileManager1 ("Mostrar en carpeta"
#                            de otras apps); lo lanza D-Bus con el .service de
#                            ~/.local/share/dbus-1/services
# Luciole es solo Wayland: fuera de Hyprland (Cinnamon) siempre nemo.
# Las carpetas abiertas con xdg-open van por apply_files en theme-switch.sh.

fm=nemo
if [[ $XDG_CURRENT_DESKTOP == Hyprland && -n $WAYLAND_DISPLAY ]]; then
    # shellcheck source=/dev/null
    fm=$(source ~/.config/hypr/themes/current/theme.sh 2>/dev/null; echo "${FILE_MANAGER:-nemo}")
    # Si el elegido no esta instalado, el otro
    command -v "$fm" >/dev/null || { [[ $fm == nemo ]] && fm=luciole || fm=nemo; }
fi

case $fm:${1-} in
    luciole:--dbus) exec luciole --file-manager-service ;;
    nemo:--dbus)    exec nemo --no-default-window ;;
    *)              exec "$fm" "$HOME" ;;
esac
