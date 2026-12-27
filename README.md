# Uranio

App de iPhone (SwiftUI, sin librerías) y dashboard para Linux.

- **iPhone (iOS 26):** inicio con la clase de ahora, tareas de Google Classroom y manuales con avisos, horario, calificaciones, asistencia, exámenes, agenda, fotos y archivos. Widgets de clase, entregas y examen.
- **PC:** app de escritorio (GTK4 + WebKit) sobre `linux/uranio_server.py`, que recibe los datos y sirve el dashboard.

## PC

```sh
linux/instalar.sh
```

Deja «Uranio» en el menú de aplicaciones y arranca el servidor con tu sesión. Necesita Python 3, PyGObject, libadwaita, WebKitGTK 6 y `python3-qrcode`. Sin instalar: `python3 linux/uranio_server.py` y abre `http://127.0.0.1:8787`.

Para vincular, escanea el QR de «Vincular iPhone». Lo recibido queda en `~/Uranio/`. Las clases, exámenes, entregas y eventos se escriben en `~/.calendars/uranio.ics`.

El dashboard solo se abre desde la propia PC. El iPhone se conecta por la red local **sin cifrar**: úsalo en una Wi-Fi de confianza.

## iPhone

El IPA sin firmar lo genera GitHub Actions (`.github/workflows/build.yml`), que necesita el secreto `GOOGLE_CLIENT_ID` (cliente OAuth de tipo iOS). Se instala con SideStore o AltStore.

La app sincroniza al abrirla.
