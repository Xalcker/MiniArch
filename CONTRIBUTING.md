# Guia De Contribucion

Gracias por contribuir a MiniArch. El repositorio mantiene cinco caminos de
instalacion basados en Cage:

- Cage/YARG: `install-cage-yarg.sh`, `lib/cage.sh`, `lib/yarg.sh`.
- Cage/Clone Hero: `install-cage-clonehero.sh`, `lib/cage.sh`,
  `lib/clonehero.sh`.
- Cage/RPCS3: `install-cage-rpcs3.sh`, `lib/cage.sh`, `lib/rpcs3.sh`.
- Cage/Rock Band 3 recompilado: `install-cage-rb3-recomp.sh`, `lib/cage.sh`,
  `lib/rb3_recomp.sh`, `lib/rb3_recomp_ajustes.py`.
- Cage/foot: `install-cage-kiosk.sh`.

Cuando cambies modulos compartidos en `lib/`, revisa todos los caminos.

## Flujo Recomendado

1. Crea una rama desde `main`.
2. Haz cambios acotados.
3. Actualiza README/SECURITY/CHANGELOG si cambia comportamiento visible.
4. Ejecuta pruebas y validacion de sintaxis.
5. Abre un pull request con el resumen y pruebas ejecutadas.

## Estandares De Bash

- Usa `#!/usr/bin/env bash` para scripts nuevos.
- Usa `set -euo pipefail` donde sea razonable.
- Cita variables: `"$var"`.
- Usa `[[ ... ]]` para condiciones.
- Declara variables locales dentro de funciones.
- Maneja errores con mensajes claros:

```bash
if ! comando; then
    log_error "Descripcion del fallo"
    return 1
fi
```

## Modulos

Mantener responsabilidades claras:

- `validation.sh`: validaciones de entorno, seguridad, red y disco.
- `partitioning.sh`: particionado, formateo, montaje y swap.
- `base_install.sh`: sistema base y fstab.
- `bootloader.sh`: GRUB.
- `common.sh`: logging, `run_quiet`, prompts y limpieza compartidos por los
  instaladores.
- `plymouth.sh`: Plymouth compartido.
- `drivers.sh`: audio, codecs, Bluetooth y drivers compartidos.
- `cage.sh`: Cage, usuario y wrapper de YARG.
- `kiosk_runtime.sh`: prologo del wrapper (entorno, DBus, PipeWire), menu de
  mantenimiento y `cage-kiosk.service` comunes a YARG, Clone Hero, RPCS3 y Rock
  Band 3 recompilado. Un arreglo del arranque o del menu se hace aqui y no en cada
  app.
- `yarg.sh`: descarga/configuracion de YARG, Samba y updater.
- `clonehero.sh`: descarga/configuracion de Clone Hero, Samba, updater y CSV.
- `rpcs3.sh`: descarga/configuracion de RPCS3, firmware, Samba, wrapper y
  updater.
- `rb3_recomp.sh`: carpeta compartida, comando `rb3-recomp`, menu y wrapper de Rock
  Band 3 recompilado. No agregues archivos del juego, su arte ni codigo generado.
- `rb3_recomp_ajustes.py`: menus de jugadores, perfiles, MIDI, microfonos y volumen
  de Rock Band 3 recompilado.
- `customization.sh`: limpieza visual, cursor y assets.
- `finalization.sh`: red, SSH opcional y desmontaje.

## Pruebas

Ejecuta BATS cuando estes en Linux/WSL:

```bash
bats tests/*.bats
```

Si corres `bats` desde Git Bash en Windows, exporta `LC_ALL=C.UTF-8` (los
nombres de prueba llevan acentos) y usa una copia con finales de linea LF.

El CI (GitHub Actions, `.github/workflows/ci.yml`) ejecuta en cada PR la
verificacion de codificacion (`scripts/check-encoding.sh`: sin BOM, mojibake ni
CRLF), `bash -n`, `shellcheck -S warning` y `bats tests/`. Puedes correr las
mismas comprobaciones en local.

Valida sintaxis de Bash:

```bash
bash -n install-cage-kiosk.sh
bash -n install-cage-yarg.sh
bash -n install-cage-clonehero.sh
bash -n install-cage-rpcs3.sh
bash -n install-cage-rb3-recomp.sh
for file in lib/*.sh; do bash -n "$file"; done
bash -n scripts/clone-miniarch.sh scripts/expand-home.sh
```

Si tocas `lib/drivers.sh`, `lib/validation.sh` o `lib/plymouth.sh`, revisa que
no rompa los caminos Cage.

Las pruebas de `scripts/clone-miniarch.sh` y `scripts/expand-home.sh`
(`test_disk_scripts.bats`) simulan las herramientas de disco: si los modificas,
pruebalos tambien en una VM con un disco de prueba y menciona en el PR como los
validaste.

## Pull Requests

Incluye:

- Que cambio.
- Por que.
- Que camino afecta: Cage/YARG, Cage/Clone Hero, Cage/RPCS3, Cage/Rock Band 3
  recompilado, Cage/foot o varios (si tocas `lib/`, revisa los cinco).
- Pruebas ejecutadas.
- Riesgos conocidos.

## Changelog

Agrega cambios relevantes en `CHANGELOG.md` bajo `[No Publicado]`.
