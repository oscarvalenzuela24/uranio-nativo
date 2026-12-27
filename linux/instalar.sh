#!/bin/sh
# Instala Uranio para tu usuario: app en el menú y servidor que arranca con la sesión.
# Quitar: systemctl --user disable --now uranio && rm -r ~/.local/share/uranio \
#   ~/.local/share/applications/com.uranio.Uranio.desktop ~/.config/systemd/user/uranio.service
set -eu

here=$(cd "$(dirname "$0")" && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
config=${XDG_CONFIG_HOME:-$HOME/.config}

mkdir -p "$data/uranio" "$data/applications" "$data/icons/hicolor/512x512/apps" "$config/systemd/user"
install -m644 "$here/uranio_server.py" "$here/uranio_app.py" "$here/dashboard.html" "$data/uranio/"
install -m644 "$here/../ios/Uranio/Assets.xcassets/AppIcon.appiconset/icon.png" \
    "$data/icons/hicolor/512x512/apps/com.uranio.Uranio.png"

cat > "$data/applications/com.uranio.Uranio.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Uranio
Comment=Tu escuela, tareas y archivos del iPhone
Exec=python3 "$data/uranio/uranio_app.py"
Icon=com.uranio.Uranio
Categories=Utility;Education;
StartupWMClass=com.uranio.Uranio
EOF

cat > "$config/systemd/user/uranio.service" <<EOF
[Unit]
Description=Uranio: recibe los datos del iPhone

[Service]
ExecStart=/usr/bin/python3 "$data/uranio/uranio_server.py"
Restart=on-failure

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable --quiet uranio.service
systemctl --user restart uranio.service
update-desktop-database -q "$data/applications" 2>/dev/null || true
echo "Listo: abre «Uranio» desde el menú de aplicaciones."
