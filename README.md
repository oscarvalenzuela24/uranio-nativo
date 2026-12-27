# Uranio

App de iPhone (SwiftUI, sin librerías) y dashboard para Linux.

- **iPhone (iOS 26):** inicio con la clase de ahora, tareas de Google Classroom y manuales con avisos, horario, calificaciones, asistencia, exámenes, agenda, fotos y archivos. Widgets de clase, entregas y examen.
- **PC:** app nativa en Rust con GTK4 (`linux/`), con una sola superficie translúcida (la opacidad se ajusta en el engrane); recibe los datos del iPhone. Para el esmerilado, el compositor debe desenfocar la ventana `com.uranio.Uranio` (en Hyprland, `no_blur = false`).

## PC

```sh
linux/instalar.sh
```

Compila, deja «Uranio» en el menú de aplicaciones y arranca el servidor (`uranio --servidor`) con tu sesión. Necesita `cargo` y `gtk4-devel`.

Para vincular, toca «iPhone», abajo en la barra lateral, y escanea el QR. Lo recibido queda en `~/Uranio/`. Las clases, exámenes, entregas y eventos se escriben en `~/.calendars/uranio.ics`.

El dashboard solo se abre desde la propia PC. El iPhone se conecta por la red local **sin cifrar**: úsalo en una Wi-Fi de confianza.

## iPhone

El IPA sin firmar lo genera GitHub Actions (`.github/workflows/build.yml`), que necesita el secreto `GOOGLE_CLIENT_ID` (cliente OAuth de tipo iOS). Se instala con SideStore o AltStore.

La app sincroniza al abrirla.
