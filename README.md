# Uranio

App de iPhone (SwiftUI, sin librerías) y dashboard para Linux.

- **iPhone:** tareas de Google Classroom y manuales con avisos, horario, calificaciones, asistencia, exámenes, calendario y recordatorios, fotos, archivos en los dos sentidos.
- **PC:** `linux/uranio_server.py` recibe los datos y sirve el dashboard. Solo necesita Python 3.

## PC

```sh
python3 linux/uranio_server.py
```

Abre `http://127.0.0.1:8787`. Ahí aparecen la dirección y el código para vincular el iPhone.
Lo recibido queda en `~/Uranio/`.

El dashboard solo se abre desde la propia PC. El iPhone se conecta por la red local **sin cifrar**: úsalo en una Wi-Fi de confianza.

## iPhone

El IPA sin firmar lo genera GitHub Actions (`.github/workflows/build.yml`), que necesita el secreto `GOOGLE_CLIENT_ID` (cliente OAuth de tipo iOS). Se instala con SideStore o AltStore.

La app sincroniza al abrirla.
