#!/bin/sh
# Compila e instala Uranio para tu usuario: app en el menú y servidor que arranca con la sesión.
# Necesita: cargo, gtk4-devel.
# Quitar: systemctl --user disable --now uranio && rm -r ~/.local/share/uranio \
#   ~/.local/share/applications/com.uranio.Uranio.desktop ~/.config/systemd/user/uranio.service
set -eu

here=$(cd "$(dirname "$0")" && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
config=${XDG_CONFIG_HOME:-$HOME/.config}

cargo build --release --locked --quiet --manifest-path "$here/Cargo.toml" --target-dir "$here/target"

mkdir -p "$data/uranio" "$data/applications" "$data/icons/hicolor/512x512/apps" "$config/systemd/user"
# `install` sustituye el binario aunque el anterior esté en marcha.
install -m755 "$here/target/release/uranio" "$data/uranio/uranio"
install -m644 "$here/../ios/Uranio/Assets.xcassets/AppIcon.appiconset/icon.png" \
    "$data/icons/hicolor/512x512/apps/com.uranio.Uranio.png"
# Restos de la versión anterior en Python.
rm -rf "$data/uranio/uranio_server.py" "$data/uranio/uranio_app.py" "$data/uranio/dashboard.html" "$data/uranio/__pycache__"

cat > "$data/applications/com.uranio.Uranio.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Uranio
Comment=Tu escuela, tareas y archivos del iPhone
Exec="$data/uranio/uranio"
Icon=com.uranio.Uranio
Categories=Utility;Education;
StartupWMClass=com.uranio.Uranio
EOF

cat > "$config/systemd/user/uranio.service" <<EOF
[Unit]
Description=Uranio: recibe los datos del iPhone

[Service]
ExecStart="$data/uranio/uranio" --servidor
Restart=on-failure

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable --quiet uranio.service
systemctl --user restart uranio.service
update-desktop-database -q "$data/applications" 2>/dev/null || true
echo "Listo: abre «Uranio» desde el menú de aplicaciones."
