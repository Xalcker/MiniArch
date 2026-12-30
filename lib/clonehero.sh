#!/bin/bash

if ! declare -F run_quiet >/dev/null; then
    run_quiet() { "$@"; }
fi

# Clone Hero download, configuration, Samba and updater helpers.

normalize_clonehero_songs_dir() {
    local canonical_songs_dir="/home/$KIOSK_USER/Songs"

    if [[ "${CLONEHERO_SONGS_DIR:-}" == "/opt/CloneHero/Songs" ]]; then
        log "CLONEHERO_SONGS_DIR=/opt/CloneHero/Songs detectado; usando $canonical_songs_dir"
        CLONEHERO_SONGS_DIR="$canonical_songs_dir"
    fi
}

resolve_clonehero_download_url() {
    local api_url asset_regex release_json release_url

    if [[ "$CLONEHERO_RELEASE_CHANNEL" != "latest" ]]; then
        return 0
    fi

    api_url="$CLONEHERO_API_URL"
    asset_regex="$CLONEHERO_ASSET_REGEX"

    log "Resolviendo URL del release mas reciente de Clone Hero"
    if ! release_json=$(github_api_get "$api_url"); then
        return 1
    fi

    release_url=$(printf '%s\n' "$release_json" \
        | grep -E '"browser_download_url":' \
        | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
        | grep -Eiv 'aarch64|arm64' \
        | grep -Ei "$asset_regex" \
        | head -n 1 || true)

    if [[ -z "$release_url" ]]; then
        release_url=$(printf '%s\n' "$release_json" \
            | grep -E '"browser_download_url":' \
            | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
            | grep -Eiv 'aarch64|arm64' \
            | grep -Ei 'linux.*\.(zip|tar\.xz|tar\.gz|tar|appimage)$' \
            | head -n 1 || true)
    fi

    if [[ -z "$release_url" ]]; then
        log_error "No se encontro asset Linux para Clone Hero en el ultimo release"
        return 1
    fi

    CLONEHERO_URL="$release_url"
    CLONEHERO_SHA256="$(github_asset_sha256 "$release_json" "$release_url")"
    log "Clone Hero seleccionado: $CLONEHERO_URL"
}

install_clonehero() {
    normalize_clonehero_songs_dir

    log "Descargando e instalando Clone Hero en /opt/CloneHero"

    local package_file="/mnt/root/CloneHero.download"
    local chroot_package_file="/root/CloneHero.download"

    mkdir -p /mnt/root /mnt/opt/CloneHero

    if ! run_quiet curl -fL --retry 3 --retry-delay 2 -o "$package_file" "$CLONEHERO_URL"; then
        log_error "Fallo al descargar Clone Hero"
        return 1
    fi

    if [[ ! -s "$package_file" ]]; then
        log_error "La descarga de Clone Hero quedo vacia en $package_file"
        return 1
    fi

    verify_sha256 "$package_file" "${CLONEHERO_SHA256:-}" || return 1

    if ! arch-chroot /mnt test -s "$chroot_package_file"; then
        log_error "El paquete de Clone Hero no existe dentro del chroot"
        return 1
    fi

    run_quiet arch-chroot /mnt rm -rf /opt/CloneHero/.new
    run_quiet arch-chroot /mnt mkdir -p /opt/CloneHero/.new

    case "${CLONEHERO_URL,,}" in
        *.zip)
            if ! arch-chroot /mnt unzip -tq "$chroot_package_file" >/dev/null; then
                log_error "El ZIP descargado de Clone Hero no es valido"
                return 1
            fi
            if ! run_quiet arch-chroot /mnt unzip -o "$chroot_package_file" -d /opt/CloneHero/.new; then
                log_error "Fallo al descomprimir Clone Hero"
                return 1
            fi
            ;;
        *.tar.xz|*.txz|*.tar.gz|*.tgz|*.tar)
            if ! run_quiet arch-chroot /mnt tar -xf "$chroot_package_file" -C /opt/CloneHero/.new; then
                log_error "Fallo al extraer Clone Hero"
                return 1
            fi
            ;;
        *.appimage)
            if ! run_quiet arch-chroot /mnt install -m 0755 "$chroot_package_file" /opt/CloneHero/.new/CloneHero.AppImage; then
                log_error "Fallo al instalar AppImage de Clone Hero"
                return 1
            fi
            ;;
        *)
            log_error "Formato de Clone Hero no soportado: $CLONEHERO_URL"
            return 1
            ;;
    esac

    run_quiet arch-chroot /mnt bash -c 'shopt -s dotglob nullglob; items=(/opt/CloneHero/.new/*); if [[ ${#items[@]} -eq 1 && -d ${items[0]} ]]; then cp -a "${items[0]}"/. /opt/CloneHero/; else cp -a /opt/CloneHero/.new/. /opt/CloneHero/; fi'
    run_quiet arch-chroot /mnt rm -rf /opt/CloneHero/.new
    run_quiet arch-chroot /mnt find /opt/CloneHero -maxdepth 2 -type f \( -iname 'Clone Hero*' -o -iname 'CloneHero*' -o -iname 'clonehero' -o -iname '*.AppImage' \) -exec chmod +x {} +
    run_quiet arch-chroot /mnt mkdir -p "$CLONEHERO_SONGS_DIR" "$CLONEHERO_DATA_DIR"
    # Marca de la URL instalada: update-clonehero no descarga si ya esta la ultima version.
    printf '%s\n' "$CLONEHERO_URL" > /mnt/opt/CloneHero/.install-url
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" /opt/CloneHero "$CLONEHERO_DATA_DIR"
    rm -f "$package_file"
}

configure_clonehero_default_settings() {
    normalize_clonehero_songs_dir

    log "Configurando carpeta fija de canciones de Clone Hero: $CLONEHERO_SONGS_DIR"

    mkdir -p "/mnt${CLONEHERO_DATA_DIR}" "/mnt${CLONEHERO_SONGS_DIR}"
    arch-chroot /mnt ln -sfnT "$CLONEHERO_SONGS_DIR" "$CLONEHERO_DATA_DIR/Songs"
    if [[ "$CLONEHERO_SONGS_DIR" != "/home/$KIOSK_USER/Songs" ]]; then
        arch-chroot /mnt ln -sfnT "$CLONEHERO_SONGS_DIR" "/home/$KIOSK_USER/Songs"
    fi

    if ! arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$CLONEHERO_DATA_DIR" "$CLONEHERO_SONGS_DIR" "/home/$KIOSK_USER"; then
        log_error "Fallo al asignar permisos de Clone Hero"
        return 1
    fi
}

configure_clonehero_samba_share() {
    normalize_clonehero_songs_dir

    local songs_dir="$CLONEHERO_SONGS_DIR"

    log "Configurando Samba para compartir canciones de Clone Hero"

    mkdir -p /mnt/etc/samba /mnt/var/log/samba "/mnt${songs_dir}"
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$songs_dir"
    run_quiet arch-chroot /mnt chmod 775 "$songs_dir"

    write_samba_share "Clone Hero Kiosk" "CloneHero-Songs" "$songs_dir"

    if ! run_quiet arch-chroot /mnt systemctl enable smb.service nmb.service; then
        log_error "Fallo al habilitar servicios Samba"
        return 1
    fi

    if ! printf '%s\n%s\n' "$KIOSK_PASSWORD" "$KIOSK_PASSWORD" | arch-chroot /mnt smbpasswd -s -a "$KIOSK_USER"; then
        log_error "Fallo al registrar $KIOSK_USER en Samba"
        return 1
    fi
}

install_clonehero_update_script() {
    normalize_clonehero_songs_dir

    log "Instalando updater /usr/local/bin/update-clonehero"

    mkdir -p /mnt/usr/local/bin
    cat > /mnt/usr/local/bin/update-clonehero << EOF
#!/usr/bin/env bash
set -euo pipefail

CLONEHERO_URL="$CLONEHERO_URL"
CLONEHERO_RELEASE_CHANNEL="$CLONEHERO_RELEASE_CHANNEL"
CLONEHERO_API_URL="$CLONEHERO_API_URL"
CLONEHERO_ASSET_REGEX="$CLONEHERO_ASSET_REGEX"
INSTALL_DIR="/opt/CloneHero"
SONGS_DIR="$CLONEHERO_SONGS_DIR"
PACKAGE_FILE=""
DIGEST_FILE=""
# sha256 opcional para la URL fija; en el canal latest se usa el digest que
# publica la API de GitHub.
CLONEHERO_SHA256="${CLONEHERO_SHA256:-}"
OWNER="$KIOSK_USER"
# URL instalada; el nombre lleva la version. --force reinstala igual.
URL_MARK="\$INSTALL_DIR/.install-url"
FORCE=false
[[ "\${1:-}" == "--force" ]] && FORCE=true

if [[ \${EUID} -ne 0 ]]; then
    echo "Este script debe ejecutarse como root." >&2
    exit 1
fi

github_api_get() {
    local url="\$1" body_file code
    local -a auth=()
    [[ -n "\${GITHUB_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer \$GITHUB_TOKEN")
    body_file="\$(mktemp)"
    code="\$(curl -sSL "\${auth[@]}" -o "\$body_file" -w '%{http_code}' "\$url")" || code="000"
    if [[ "\$code" == "200" ]]; then
        cat "\$body_file"
        rm -f "\$body_file"
        return 0
    fi
    rm -f "\$body_file"
    case "\$code" in
        403|429)
            echo "GitHub rechazo la consulta a \$url (HTTP \$code): probable limite de 60 peticiones/hora por IP." >&2
            echo "Usa sudo --preserve-env=GITHUB_TOKEN con GITHUB_TOKEN exportado, o el canal fijo." >&2
            ;;
        *)
            echo "Fallo al consultar \$url (HTTP \$code)" >&2
            ;;
    esac
    return 1
}

github_asset_sha256() {
    local json="\$1" url="\$2"
    printf '%s\n' "\$json" | awk -v url="\$url" '
        /"digest":/ { d = \$0 }
        /"browser_download_url":/ {
            if (index(\$0, url) && match(d, /sha256:[0-9a-fA-F]{64}/)) {
                print substr(d, RSTART + 7, 64)
                exit
            }
            d = ""
        }'
}

verify_sha256() {
    local file="\$1" expected="\${2:-}" actual
    [[ -z "\$expected" ]] && return 0
    actual="\$(sha256sum "\$file" | cut -d' ' -f1)"
    if [[ "\${actual,,}" != "\${expected,,}" ]]; then
        echo "sha256 no coincide: esperado \$expected, obtenido \$actual" >&2
        return 1
    fi
    echo "sha256 verificado: \$expected"
}

resolve_latest_release_url() {
    local release_json release_url
    release_json="\$(github_api_get "\$CLONEHERO_API_URL")"
    release_url="\$(printf '%s\n' "\$release_json" \
        | grep -E '"browser_download_url":' \
        | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
        | grep -Eiv 'aarch64|arm64' \
        | grep -Ei "\$CLONEHERO_ASSET_REGEX" \
        | head -n 1 || true)"

    if [[ -z "\$release_url" ]]; then
        release_url="\$(printf '%s\n' "\$release_json" \
            | grep -E '"browser_download_url":' \
            | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
            | grep -Eiv 'aarch64|arm64' \
            | grep -Ei 'linux.*\.(zip|tar\.xz|tar\.gz|tar|appimage)$' \
            | head -n 1 || true)"
    fi

    if [[ -z "\$release_url" ]]; then
        echo "No se encontro asset Linux para Clone Hero." >&2
        return 1
    fi

    github_asset_sha256 "\$release_json" "\$release_url" > "\$DIGEST_FILE"
    printf '%s\n' "\$release_url"
}

PACKAGE_FILE="\$(mktemp /var/tmp/update-clonehero.XXXXXX)"
DIGEST_FILE="\$(mktemp /var/tmp/update-clonehero.XXXXXX)"
trap 'rm -f "\$PACKAGE_FILE" "\$DIGEST_FILE"' EXIT

if [[ "\$CLONEHERO_RELEASE_CHANNEL" == "latest" ]]; then
    echo "Resolviendo latest desde \$CLONEHERO_API_URL"
    CLONEHERO_URL="\$(resolve_latest_release_url)"
    CLONEHERO_SHA256="\$(cat "\$DIGEST_FILE")"
fi

if [[ "\$FORCE" != "true" && -r "\$URL_MARK" && "\$(cat "\$URL_MARK")" == "\$CLONEHERO_URL" ]]; then
    echo "Clone Hero ya esta en la ultima version (\$(basename "\$CLONEHERO_URL")); no se descarga nada."
    echo "Usa update-clonehero --force para reinstalarlo igual."
    exit 0
fi

echo "Descargando Clone Hero desde: \$CLONEHERO_URL"
curl -fsSL --retry 3 --retry-delay 2 -o "\$PACKAGE_FILE" "\$CLONEHERO_URL"
verify_sha256 "\$PACKAGE_FILE" "\$CLONEHERO_SHA256"
rm -rf "\$INSTALL_DIR/.new"
if [[ "\$SONGS_DIR" == "\$INSTALL_DIR/Songs" ]]; then
    SONGS_DIR="/home/\$OWNER/Songs"
fi
mkdir -p "\$INSTALL_DIR/.new" "\$SONGS_DIR"

case "\${CLONEHERO_URL,,}" in
    *.zip)
        unzip -tq "\$PACKAGE_FILE" >/dev/null
        unzip -o "\$PACKAGE_FILE" -d "\$INSTALL_DIR/.new" >/dev/null
        ;;
    *.tar.xz|*.txz|*.tar.gz|*.tgz|*.tar)
        tar -xf "\$PACKAGE_FILE" -C "\$INSTALL_DIR/.new"
        ;;
    *.appimage)
        install -m 0755 "\$PACKAGE_FILE" "\$INSTALL_DIR/.new/CloneHero.AppImage"
        ;;
    *)
        echo "Formato no soportado: \$CLONEHERO_URL" >&2
        exit 1
        ;;
esac

shopt -s dotglob nullglob
items=("\$INSTALL_DIR/.new"/*)
if [[ \${#items[@]} -eq 1 && -d \${items[0]} ]]; then
    cp -a "\${items[0]}"/. "\$INSTALL_DIR/"
else
    cp -a "\$INSTALL_DIR/.new"/. "\$INSTALL_DIR/"
fi
rm -rf "\$INSTALL_DIR/.new"
find "\$INSTALL_DIR" -maxdepth 2 -type f \( -iname 'Clone Hero*' -o -iname 'CloneHero*' -o -iname 'clonehero' -o -iname '*.AppImage' \) -exec chmod +x {} +
printf '%s\n' "\$CLONEHERO_URL" > "\$URL_MARK"
chown -R "\$OWNER:\$OWNER" "\$INSTALL_DIR" "\$SONGS_DIR"
rm -f "\$PACKAGE_FILE"

echo "Clone Hero actualizado en \$INSTALL_DIR"
EOF

    chmod +x /mnt/usr/local/bin/update-clonehero
}

install_clonehero_song_download_script() {
    normalize_clonehero_songs_dir

    local user_home="/mnt/home/$KIOSK_USER"
    local script_path="$user_home/download-clonehero-songs.sh"
    local links_target="$user_home/links.csv"
    local links_source="${SCRIPT_DIR:-.}/links.csv"

    log "Instalando descargador de canciones Clone Hero en /home/$KIOSK_USER"

    mkdir -p "$user_home" "/mnt${CLONEHERO_SONGS_DIR}"

    if [[ -f "$links_source" ]]; then
        cp "$links_source" "$links_target"
    elif [[ ! -f "$links_target" ]]; then
        touch "$links_target"
    fi

    cat > "$script_path" << EOF
#!/usr/bin/env bash
set -euo pipefail

LINKS_FILE="\${1:-\$HOME/links.csv}"
SONGS_DIR="${CLONEHERO_SONGS_DIR}"

if [[ -r /dev/tty ]]; then
    exec 3</dev/tty
else
    exec 3<&0
fi

trim() {
    local value="\$1"
    value="\${value#"\${value%%[![:space:]]*}"}"
    value="\${value%"\${value##*[![:space:]]}"}"
    printf '%s' "\$value"
}

sanitize_filename() {
    local value="\$1"
    value="\$(trim "\$value")"
    value="\${value//\"/}"
    value="\${value//\\'/}"
    value="\$(printf '%s' "\$value" | tr '/\\\\:*?<>|' '_' | tr -s ' ')"
    value="\${value%.}"
    value="\${value:-download}"
    printf '%s' "\$value"
}

unique_path() {
    local path="\$1"
    local dir base ext candidate i
    dir="\$(dirname -- "\$path")"
    base="\$(basename -- "\$path")"
    ext=""

    if [[ "\$base" == *.* ]]; then
        ext=".\${base##*.}"
        base="\${base%.*}"
    fi

    candidate="\$dir/\$base\$ext"
    i=1
    while [[ -e "\$candidate" ]]; do
        candidate="\$dir/\$base-\$i\$ext"
        i=\$((i + 1))
    done

    printf '%s' "\$candidate"
}

extract_url() {
    local line="\$1"
    printf '%s\n' "\$line" | grep -Eo 'https?://[^,"]+' | head -n 1 || true
}

extract_label() {
    local line="\$1"
    local url="\$2"
    local label

    label="\${line%%,*}"
    label="\$(trim "\$label")"
    label="\${label%\"}"
    label="\${label#\"}"

    if [[ -z "\$label" || "\$label" == "\$url" || "\$label" == http* ]]; then
        label="\$(basename "\${url%%\?*}")"
    fi

    printf '%s' "\${label:-download}"
}

google_drive_file_id() {
    local url="\$1"

    if [[ "\$url" =~ /file/d/([^/?#]+) ]]; then
        printf '%s' "\${BASH_REMATCH[1]}"
        return 0
    fi

    if [[ "\$url" =~ [\?\&]id=([^&#]+) ]]; then
        printf '%s' "\${BASH_REMATCH[1]}"
        return 0
    fi

    printf ''
}

infer_extension() {
    local file_path="\$1"
    local mime

    if ! command -v file >/dev/null 2>&1; then
        printf ''
        return 0
    fi

    mime="\$(file -b --mime-type "\$file_path" 2>/dev/null || true)"
    case "\$mime" in
        application/zip) printf '.zip' ;;
        application/x-7z-compressed) printf '.7z' ;;
        application/x-rar*) printf '.rar' ;;
        audio/mpeg) printf '.mp3' ;;
        audio/ogg) printf '.ogg' ;;
        audio/flac) printf '.flac' ;;
        text/html) printf '.html' ;;
        *) printf '' ;;
    esac
}

download_to_temp() {
    local url="\$1"
    local tmp_file="\$2"
    local drive_id="\$3"

    if [[ -n "\$drive_id" ]]; then
        local cookie_file confirm html_probe drive_url
        cookie_file="\$(mktemp)"
        html_probe="\$(mktemp)"

        curl -fL --retry 3 --retry-delay 2 -c "\$cookie_file" \
            -o "\$tmp_file" "https://drive.google.com/uc?export=download&id=\$drive_id"

        if grep -qiE 'confirm=|download_warning|Google Drive' "\$tmp_file"; then
            cp "\$tmp_file" "\$html_probe"
            confirm="\$(grep -Eo 'confirm=[0-9A-Za-z_-]+' "\$html_probe" | head -n 1 | cut -d= -f2)"
            drive_url="\$(grep -Eo 'https://drive\\.usercontent\\.google\\.com/download[^"]+' "\$html_probe" | head -n 1 | sed 's/&amp;/\\&/g')"
            if [[ -z "\$drive_url" ]]; then
                drive_url="\$(grep -Eo '/uc\\?export=download[^"]+' "\$html_probe" | head -n 1 | sed 's/&amp;/\\&/g')"
                [[ -n "\$drive_url" ]] && drive_url="https://drive.google.com\$drive_url"
            fi

            if [[ -n "\$drive_url" ]]; then
                curl -fL --retry 3 --retry-delay 2 -b "\$cookie_file" -o "\$tmp_file" "\$drive_url"
            else
                [[ -z "\$confirm" ]] && confirm="t"
                curl -fL --retry 3 --retry-delay 2 -b "\$cookie_file" \
                    -o "\$tmp_file" "https://drive.google.com/uc?export=download&confirm=\$confirm&id=\$drive_id"
            fi
        fi

        rm -f "\$cookie_file" "\$html_probe"
        return 0
    fi

    curl -fL --retry 3 --retry-delay 2 -o "\$tmp_file" "\$url"
}

download_link() {
    local url="\$1"
    local label="\$2"
    local drive_id tmp_file ext target unzip_answer

    drive_id="\$(google_drive_file_id "\$url")"
    tmp_file="\$(mktemp -p "\$SONGS_DIR" ".download.XXXXXX")"

    if ! download_to_temp "\$url" "\$tmp_file" "\$drive_id"; then
        rm -f "\$tmp_file"
        return 1
    fi

    if [[ ! -s "\$tmp_file" ]]; then
        rm -f "\$tmp_file"
        echo "La descarga quedo vacia: \$url" >&2
        return 1
    fi

    label="\$(sanitize_filename "\$label")"
    ext="\$(infer_extension "\$tmp_file")"

    if [[ "\$ext" == ".html" ]]; then
        rm -f "\$tmp_file"
        echo "La descarga devolvio HTML en vez del archivo. Revisa permisos del enlace." >&2
        return 1
    fi

    if [[ "\$label" != *.* && -n "\$ext" && "\$ext" != ".html" ]]; then
        label="\$label\$ext"
    fi

    target="\$(unique_path "\$SONGS_DIR/\$label")"
    mv "\$tmp_file" "\$target"

    if [[ "\$target" == *.zip ]]; then
        read -r -p "Extraer ZIP en Songs y borrar el ZIP? [s/N]: " unzip_answer <&3
        case "\${unzip_answer,,}" in
            s|y|si|yes)
                if unzip -o "\$target" -d "\$SONGS_DIR"; then
                    rm -f "\$target"
                    echo "Extraido en \$SONGS_DIR"
                else
                    echo "Fallo la extraccion; se conserva \$target" >&2
                    return 1
                fi
                ;;
            *)
                echo "Guardado: \$target"
                ;;
        esac
    else
        echo "Guardado: \$target"
    fi
}

if [[ ! -f "\$LINKS_FILE" ]]; then
    echo "No existe \$LINKS_FILE" >&2
    exit 1
fi

mkdir -p "\$SONGS_DIR"

line_number=0
while IFS= read -r raw_line || [[ -n "\$raw_line" ]]; do
    line_number=\$((line_number + 1))
    line="\$(trim "\$raw_line")"

    [[ -z "\$line" || "\$line" == \#* ]] && continue
    [[ "\${line,,}" =~ ^(name|nombre|title|titulo), ]] && continue

    url="\$(trim "\$(extract_url "\$line")")"
    if [[ -z "\$url" ]]; then
        echo "Linea \$line_number sin URL, omitida."
        continue
    fi

    label="\$(extract_label "\$line" "\$url")"

    echo ""
    echo "[\$line_number] \$label"
    echo "\$url"
    read -r -p "Descargar este enlace? [s/N]: " answer <&3
    case "\${answer,,}" in
        s|y|si|yes)
            if ! download_link "\$url" "\$label"; then
                echo "Fallo la descarga de: \$url" >&2
            fi
            ;;
        *)
            echo "Omitido."
            ;;
    esac
done < "\$LINKS_FILE"

echo ""
echo "Descargas revisadas. Carpeta Songs: \$SONGS_DIR"
EOF

    chmod +x "$script_path"
    if [[ "$CLONEHERO_SONGS_DIR" != "/home/$KIOSK_USER/Songs" ]]; then
        arch-chroot /mnt ln -sfnT "$CLONEHERO_SONGS_DIR" "/home/$KIOSK_USER/Songs"
    fi
    arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER"
    arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$CLONEHERO_SONGS_DIR"
}

install_clonehero_cage_wrapper() {
    log "Creando menu de mantenimiento y wrapper /usr/local/bin/run-clonehero.sh"

    install_kiosk_menu "Clone Hero" "Volver a Clone Hero" "Actualizar Clone Hero" "/usr/local/bin/update-clonehero"

    {
        kiosk_wrapper_prelude "run-clonehero" "/home/$KIOSK_USER" "${CLONEHERO_FORCE_SOFTWARE_RENDER:-false}" "${CLONEHERO_AUDIO_VOLUME-}" "${CLONEHERO_PIPEWIRE_QUANTUM-}" "${CURSOR_HIDE_SECONDS:-3}"
        cat <<'WRAPPER'

CLONEHERO_SCREEN_WIDTH="__CLONEHERO_SCREEN_WIDTH__"
CLONEHERO_SCREEN_HEIGHT="__CLONEHERO_SCREEN_HEIGHT__"
CLONEHERO_EXIT_MENU="__CLONEHERO_EXIT_MENU__"
CLONEHERO_DATA_DIR="__CLONEHERO_DATA_DIR__"

start_kiosk_exit_hotkey /opt/CloneHero/
start_kiosk_audio "Clone Hero"

find_clonehero_bin() {
    find /opt/CloneHero -maxdepth 2 -type f \( -iname 'Clone Hero*' -o -iname 'CloneHero*' -o -iname 'clonehero' -o -iname '*.AppImage' \) -executable -print -quit 2>/dev/null
}

build_clonehero_args() {
    CLONEHERO_ARGS=("-persistentDataPath" "$CLONEHERO_DATA_DIR")

    if [[ -n "$CLONEHERO_SCREEN_WIDTH" && -n "$CLONEHERO_SCREEN_HEIGHT" ]]; then
        echo "run-clonehero: resolucion ${CLONEHERO_SCREEN_WIDTH}x${CLONEHERO_SCREEN_HEIGHT}" >&2
        CLONEHERO_ARGS+=(
            -screen-width "$CLONEHERO_SCREEN_WIDTH"
            -screen-height "$CLONEHERO_SCREEN_HEIGHT"
            -screen-fullscreen 1
        )
    fi
}

while true; do
    CLONEHERO_BIN="$(find_clonehero_bin)"

    if [[ -n "$CLONEHERO_BIN" ]]; then
        echo "Iniciando Clone Hero: $CLONEHERO_BIN" >&2
        build_clonehero_args
        run_in_cage "$CLONEHERO_BIN" "${CLONEHERO_ARGS[@]}" || \
            echo "Aviso: Clone Hero/Cage termino con codigo $?" >&2
    else
        echo "No se encontro Clone Hero en /opt/CloneHero; abriendo menu de mantenimiento." >&2
    fi

    case "${CLONEHERO_EXIT_MENU,,}" in
        restart|relaunch|volver|clonehero)
            echo "run-clonehero: relanzando Clone Hero automaticamente" >&2
            sleep 1
            continue
            ;;
        never|off|false|no)
            echo "run-clonehero: menu deshabilitado; saliendo" >&2
            exit 0
            ;;
    esac

    echo "run-clonehero: abriendo menu de mantenimiento" >&2
    /usr/bin/cage -- /usr/bin/foot -o mouse.hide-when-typing=yes /usr/local/bin/kiosk-menu.sh || \
        echo "Aviso: menu de mantenimiento termino con codigo $?" >&2
done
WRAPPER
    } > /mnt/usr/local/bin/run-clonehero.sh

    chmod +x /mnt/usr/local/bin/run-clonehero.sh
    sed -i "s#__CLONEHERO_DATA_DIR__#$CLONEHERO_DATA_DIR#g" /mnt/usr/local/bin/run-clonehero.sh
    sed -i "s#__CLONEHERO_SCREEN_WIDTH__#${CLONEHERO_SCREEN_WIDTH:-}#g" /mnt/usr/local/bin/run-clonehero.sh
    sed -i "s#__CLONEHERO_SCREEN_HEIGHT__#${CLONEHERO_SCREEN_HEIGHT:-}#g" /mnt/usr/local/bin/run-clonehero.sh
    sed -i "s#__CLONEHERO_EXIT_MENU__#${CLONEHERO_EXIT_MENU:-always}#g" /mnt/usr/local/bin/run-clonehero.sh
}
