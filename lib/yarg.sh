#!/bin/bash

if ! declare -F run_quiet >/dev/null; then
    run_quiet() { "$@"; }
fi

# YARG download, configuration, Samba and updater helpers.

normalize_yarg_songs_dir() {
    local canonical_songs_dir="/home/$KIOSK_USER/Songs"

    if [[ "${YARG_SONGS_DIR:-}" == "/opt/YARG/Songs" ]]; then
        log "YARG_SONGS_DIR=/opt/YARG/Songs detectado; usando $canonical_songs_dir"
        YARG_SONGS_DIR="$canonical_songs_dir"
    fi
}

ensure_yarg_songs_symlink() {
    normalize_yarg_songs_dir

    local songs_dir="$YARG_SONGS_DIR"

    log "Asegurando enlace /opt/YARG/Songs -> $songs_dir"

    if ! run_quiet arch-chroot /mnt bash -c '
set -e
songs_dir="$1"
opt_songs="/opt/YARG/Songs"

mkdir -p "$songs_dir" /opt/YARG

if [[ -L "$opt_songs" || ! -e "$opt_songs" ]]; then
    ln -sfnT "$songs_dir" "$opt_songs"
elif [[ -d "$opt_songs" ]]; then
    shopt -s dotglob nullglob
    items=("$opt_songs"/*)
    if (( ${#items[@]} > 0 )); then
        mv -n "${items[@]}" "$songs_dir"/
    fi
    rm -rf "$opt_songs"
    ln -sfnT "$songs_dir" "$opt_songs"
else
    rm -f "$opt_songs"
    ln -sfnT "$songs_dir" "$opt_songs"
fi
' _ "$songs_dir"; then
        log_error "Fallo al crear enlace /opt/YARG/Songs"
        return 1
    fi

    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$songs_dir"
    run_quiet arch-chroot /mnt chown -h "$KIOSK_USER:$KIOSK_USER" /opt/YARG/Songs
}

resolve_yarg_download_url() {
    local api_url asset_regex channel_label

    case "$YARG_RELEASE_CHANNEL" in
        stable-latest|latest)
            api_url="$YARG_STABLE_API_URL"
            asset_regex="$YARG_STABLE_ASSET_REGEX"
            channel_label="stable"
            ;;
        nightly)
            api_url="$YARG_NIGHTLY_API_URL"
            asset_regex="$YARG_NIGHTLY_ASSET_REGEX"
            channel_label="nightly"
            ;;
        *)
            return 0
            ;;
    esac

    log "Resolviendo URL del $channel_label mas reciente de YARG"

    local release_json
    if ! release_json=$(github_api_get "$api_url"); then
        return 1
    fi

    local release_url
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
            | grep -Ei 'linux.*\.zip' \
            | head -n 1 || true)
    fi

    if [[ -z "$release_url" ]]; then
        log_error "No se encontro asset Linux ZIP en el ultimo release $channel_label"
        return 1
    fi

    YARG_URL="$release_url"
    YARG_SHA256="$(github_asset_sha256 "$release_json" "$release_url")"
    log "YARG $channel_label seleccionado: $YARG_URL"
}

install_yarg() {
    log "Descargando e instalando YARG en /opt/YARG"

    local yarg_zip="/mnt/root/YARG.zip"
    local chroot_yarg_zip="/root/YARG.zip"

    mkdir -p /mnt/root /mnt/opt/YARG

    if ! run_quiet curl -fL --retry 3 --retry-delay 2 -o "$yarg_zip" "$YARG_URL"; then
        log_error "Fallo al descargar YARG"
        return 1
    fi

    if [[ ! -s "$yarg_zip" ]]; then
        log_error "La descarga de YARG no genero un ZIP valido en $yarg_zip"
        return 1
    fi

    verify_sha256 "$yarg_zip" "${YARG_SHA256:-}" || return 1

    if ! arch-chroot /mnt test -s "$chroot_yarg_zip"; then
        log_error "El ZIP de YARG no existe dentro del chroot en $chroot_yarg_zip"
        return 1
    fi

    if ! arch-chroot /mnt unzip -tq "$chroot_yarg_zip" >/dev/null; then
        log_error "El ZIP descargado de YARG no es valido"
        return 1
    fi

    if ! run_quiet arch-chroot /mnt unzip -o "$chroot_yarg_zip" -d /opt/YARG; then
        log_error "Fallo al descomprimir YARG"
        return 1
    fi

    run_quiet arch-chroot /mnt find /opt/YARG -maxdepth 1 -type f -name 'YARG*' -exec chmod +x {} +
    # Marca de la URL instalada: update-yarg no descarga si ya esta la ultima version.
    printf '%s\n' "$YARG_URL" > /mnt/opt/YARG/.install-url
    ensure_yarg_songs_symlink || return 1
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" /opt/YARG
    run_quiet arch-chroot /mnt chown -h "$KIOSK_USER:$KIOSK_USER" /opt/YARG/Songs
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$YARG_SONGS_DIR"
    rm -f "$yarg_zip"
}

configure_yarg_default_settings() {
    normalize_yarg_songs_dir

    local settings_dir="/mnt${YARG_PERSISTENT_DATA_DIR}"
    local settings_file="$settings_dir/settings.json"

    log "Configurando ruta fija de canciones de YARG: $YARG_SONGS_DIR"

    mkdir -p "$settings_dir"

    cat > "$settings_file" << EOF
{
  "SongFolders": [
    "$YARG_SONGS_DIR"
  ],
  "ShowAntiPiracyDialog": false,
  "ShowEngineInconsistencyDialog": false,
  "ShowExperimentalWarningDialog": false
}
EOF

    if ! arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$YARG_PERSISTENT_DATA_DIR"; then
        log_error "Fallo al asignar permisos de configuracion YARG"
        return 1
    fi
}

configure_yarg_samba_share() {
    normalize_yarg_songs_dir

    local songs_dir="$YARG_SONGS_DIR"

    log "Configurando Samba para compartir canciones de YARG"

    mkdir -p /mnt/etc/samba /mnt/var/log/samba "/mnt${songs_dir}"
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$songs_dir"
    run_quiet arch-chroot /mnt chmod 775 "$songs_dir"

    write_samba_share "YARG Kiosk" "YARG-Songs" "$songs_dir"

    if ! run_quiet arch-chroot /mnt systemctl enable smb.service nmb.service; then
        log_error "Fallo al habilitar servicios Samba"
        return 1
    fi

    if ! printf '%s\n%s\n' "$KIOSK_PASSWORD" "$KIOSK_PASSWORD" | arch-chroot /mnt smbpasswd -s -a "$KIOSK_USER"; then
        log_error "Fallo al registrar $KIOSK_USER en Samba"
        return 1
    fi
}

install_yarg_update_script() {
    normalize_yarg_songs_dir

    log "Instalando updater /usr/local/bin/update-yarg"

    mkdir -p /mnt/usr/local/bin
    cat > /mnt/usr/local/bin/update-yarg << EOF
#!/usr/bin/env bash
set -euo pipefail

YARG_URL="$YARG_URL"
YARG_RELEASE_CHANNEL="$YARG_RELEASE_CHANNEL"
YARG_STABLE_API_URL="$YARG_STABLE_API_URL"
YARG_STABLE_ASSET_REGEX="$YARG_STABLE_ASSET_REGEX"
YARG_NIGHTLY_API_URL="$YARG_NIGHTLY_API_URL"
YARG_NIGHTLY_ASSET_REGEX="$YARG_NIGHTLY_ASSET_REGEX"
INSTALL_DIR="/opt/YARG"
SONGS_DIR="$YARG_SONGS_DIR"
ZIP_FILE=""
DIGEST_FILE=""
# sha256 opcional para la URL fija (canal stable); en los demas canales se usa
# el digest que publica la API de GitHub.
YARG_SHA256="${YARG_SHA256:-}"
OWNER="$KIOSK_USER"
# URL instalada; el nombre lleva la version. --force reinstala igual.
URL_MARK="\$INSTALL_DIR/.install-url"
FORCE=false

usage() {
    echo "Uso: update-yarg [--force] [--channel stable|stable-latest|nightly]" >&2
}

# --channel cambia el canal solo para esta ejecucion.
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        --force)
            FORCE=true
            ;;
        --channel)
            if [[ -z "\${2:-}" ]]; then
                usage
                exit 1
            fi
            YARG_RELEASE_CHANNEL="\$2"
            shift
            ;;
        *)
            usage
            exit 1
            ;;
    esac
    shift
done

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
            echo "Usa sudo --preserve-env=GITHUB_TOKEN con GITHUB_TOKEN exportado, o el canal 'stable'." >&2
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
    local api_url="\$1"
    local asset_regex="\$2"
    local channel_label="\$3"
    local release_json release_url

    release_json="\$(github_api_get "\$api_url")"

    release_url="\$(printf '%s\n' "\$release_json" \
        | grep -E '"browser_download_url":' \
        | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
        | grep -Eiv 'aarch64|arm64' \
        | grep -Ei "\$asset_regex" \
        | head -n 1 || true)"

    if [[ -z "\$release_url" ]]; then
        release_url="\$(printf '%s\n' "\$release_json" \
            | grep -E '"browser_download_url":' \
            | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
            | grep -Eiv 'aarch64|arm64' \
            | grep -Ei 'linux.*\.zip' \
            | head -n 1 || true)"
    fi

    if [[ -z "\$release_url" ]]; then
        echo "No se encontro asset Linux ZIP en el ultimo release \$channel_label." >&2
        return 1
    fi

    github_asset_sha256 "\$release_json" "\$release_url" > "\$DIGEST_FILE"
    printf '%s\n' "\$release_url"
}

ensure_songs_link() {
    local opt_songs="\$INSTALL_DIR/Songs"

    if [[ "\$SONGS_DIR" == "\$opt_songs" ]]; then
        SONGS_DIR="/home/\$OWNER/Songs"
    fi

    mkdir -p "\$SONGS_DIR" "\$INSTALL_DIR"

    if [[ -L "\$opt_songs" || ! -e "\$opt_songs" ]]; then
        ln -sfnT "\$SONGS_DIR" "\$opt_songs"
    elif [[ -d "\$opt_songs" ]]; then
        shopt -s dotglob nullglob
        local items=("\$opt_songs"/*)
        if (( \${#items[@]} > 0 )); then
            mv -n "\${items[@]}" "\$SONGS_DIR"/
        fi
        rm -rf "\$opt_songs"
        ln -sfnT "\$SONGS_DIR" "\$opt_songs"
    else
        rm -f "\$opt_songs"
        ln -sfnT "\$SONGS_DIR" "\$opt_songs"
    fi
}

ZIP_FILE="\$(mktemp /var/tmp/update-yarg.XXXXXX)"
DIGEST_FILE="\$(mktemp /var/tmp/update-yarg.XXXXXX)"
trap 'rm -f "\$ZIP_FILE" "\$DIGEST_FILE"' EXIT

case "\$YARG_RELEASE_CHANNEL" in
    stable-latest|latest)
        echo "Resolviendo latest stable desde \$YARG_STABLE_API_URL"
        YARG_URL="\$(resolve_latest_release_url "\$YARG_STABLE_API_URL" "\$YARG_STABLE_ASSET_REGEX" "stable")"
        YARG_SHA256="\$(cat "\$DIGEST_FILE")"
        ;;
    nightly)
        echo "Resolviendo latest nightly desde \$YARG_NIGHTLY_API_URL"
        YARG_URL="\$(resolve_latest_release_url "\$YARG_NIGHTLY_API_URL" "\$YARG_NIGHTLY_ASSET_REGEX" "nightly")"
        YARG_SHA256="\$(cat "\$DIGEST_FILE")"
        ;;
    stable)
        echo "Canal stable fijo en \$YARG_URL: no se busca una version mas nueva."
        echo "Para instalar el ultimo release estable: update-yarg --channel stable-latest"
        ;;
    *)
        echo "Canal desconocido '\$YARG_RELEASE_CHANNEL'; usando YARG_URL guardado." >&2
        ;;
esac

if [[ "\$FORCE" != "true" && -r "\$URL_MARK" && "\$(cat "\$URL_MARK")" == "\$YARG_URL" ]]; then
    if [[ "\$YARG_RELEASE_CHANNEL" == "stable" ]]; then
        echo "YARG ya tiene la version fija instalada (\$(basename "\$YARG_URL")); no se descarga nada."
    else
        echo "YARG ya esta en la ultima version (\$(basename "\$YARG_URL")); no se descarga nada."
    fi
    echo "Usa update-yarg --force para reinstalarla igual."
    exit 0
fi

echo "Descargando YARG desde: \$YARG_URL"
curl -fsSL --retry 3 --retry-delay 2 -o "\$ZIP_FILE" "\$YARG_URL"
verify_sha256 "\$ZIP_FILE" "\$YARG_SHA256"
unzip -tq "\$ZIP_FILE" >/dev/null
unzip -o "\$ZIP_FILE" -d "\$INSTALL_DIR" >/dev/null
ensure_songs_link
find "\$INSTALL_DIR" -maxdepth 1 -type f -name "YARG*" -exec chmod +x {} +
printf '%s\n' "\$YARG_URL" > "\$URL_MARK"
chown -R "\$OWNER:\$OWNER" "\$INSTALL_DIR"
chown -h "\$OWNER:\$OWNER" "\$INSTALL_DIR/Songs"
chown -R "\$OWNER:\$OWNER" "\$SONGS_DIR"
rm -f "\$ZIP_FILE"

echo "YARG actualizado en \$INSTALL_DIR"
EOF

    chmod +x /mnt/usr/local/bin/update-yarg
}

install_yarg_song_download_script() {
    normalize_yarg_songs_dir

    local user_home="/mnt/home/$KIOSK_USER"
    local script_path="$user_home/download-yarg-songs.sh"
    local links_target="$user_home/links.csv"
    local links_source="${SCRIPT_DIR:-.}/links.csv"

    log "Instalando descargador de canciones YARG en /home/$KIOSK_USER"

    mkdir -p "$user_home" "/mnt${YARG_SONGS_DIR}"

    if [[ -f "$links_source" ]]; then
        cp "$links_source" "$links_target"
    elif [[ ! -f "$links_target" ]]; then
        touch "$links_target"
    fi

    cat > "$script_path" << EOF
#!/usr/bin/env bash
set -euo pipefail

LINKS_FILE="\${1:-\$HOME/links.csv}"
SONGS_DIR="${YARG_SONGS_DIR}"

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
        local cookie_file confirm html_probe drive_url form_action uuid
        cookie_file="\$(mktemp)"
        html_probe="\$(mktemp)"

        curl -fL --retry 3 --retry-delay 2 -c "\$cookie_file" \
            -o "\$tmp_file" "https://drive.google.com/uc?export=download&id=\$drive_id"

        if grep -qiE 'confirm=|download_warning|Google Drive' "\$tmp_file"; then
            cp "\$tmp_file" "\$html_probe"
            confirm="\$(sed -nE 's/.*confirm=([0-9A-Za-z_-]+).*/\1/p' "\$html_probe" | head -n 1)"

            if [[ -z "\$confirm" ]]; then
                confirm="\$(grep -Eo 'confirm=[0-9A-Za-z_-]+' "\$html_probe" | head -n 1 | cut -d= -f2)"
            fi

            drive_url="\$(grep -Eo 'https://drive\\.usercontent\\.google\\.com/download[^"]+' "\$html_probe" | head -n 1 | sed 's/&amp;/\\&/g')"
            if [[ -z "\$drive_url" ]]; then
                drive_url="\$(grep -Eo '/uc\\?export=download[^"]+' "\$html_probe" | head -n 1 | sed 's/&amp;/\\&/g')"
                [[ -n "\$drive_url" ]] && drive_url="https://drive.google.com\$drive_url"
            fi

            if [[ -n "\$drive_url" ]]; then
                curl -fL --retry 3 --retry-delay 2 -b "\$cookie_file" -o "\$tmp_file" "\$drive_url"
                rm -f "\$cookie_file" "\$html_probe"
                return 0
            fi

            form_action="\$(sed -nE 's/.*<form[^>]+id="download-form"[^>]+action="([^"]+)".*/\\1/p' "\$html_probe" | head -n 1 | sed 's/&amp;/\\&/g')"
            uuid="\$(sed -nE 's/.*name="uuid" value="([^"]+)".*/\\1/p' "\$html_probe" | head -n 1)"

            if [[ -n "\$form_action" ]]; then
                [[ -z "\$confirm" ]] && confirm="t"
                drive_url="\$form_action?id=\$drive_id&export=download&confirm=\$confirm"
                [[ -n "\$uuid" ]] && drive_url="\$drive_url&uuid=\$uuid"
                curl -fL --retry 3 --retry-delay 2 -b "\$cookie_file" -o "\$tmp_file" "\$drive_url"
                rm -f "\$cookie_file" "\$html_probe"
                return 0
            fi

            if [[ -z "\$confirm" ]]; then
                rm -f "\$cookie_file" "\$html_probe"
                echo "No se pudo confirmar la descarga de Google Drive. Verifica que el enlace sea publico." >&2
                return 1
            fi

            curl -fL --retry 3 --retry-delay 2 -b "\$cookie_file" \
                -o "\$tmp_file" "https://drive.google.com/uc?export=download&confirm=\$confirm&id=\$drive_id"
        fi

        rm -f "\$cookie_file" "\$html_probe"
        return 0
    fi

    curl -fL --retry 3 --retry-delay 2 -o "\$tmp_file" "\$url"
}

download_link() {
    local url="\$1"
    local label="\$2"
    local drive_id tmp_file ext target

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
    if [[ "$YARG_SONGS_DIR" != "/home/$KIOSK_USER/Songs" && "$YARG_SONGS_DIR" != "/opt/YARG/Songs" ]]; then
        arch-chroot /mnt ln -sfnT "$YARG_SONGS_DIR" "/home/$KIOSK_USER/Songs"
    fi
    arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER"
    arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$YARG_SONGS_DIR"
}
