#!/usr/bin/env bash
# Backup cifrado y con historial (restic) al disco LUKS de /mnt/backup.
#   backup-home.sh init             pide la contraseña y crea el repositorio
#   backup-home.sh run              copia + rotacion (timer diario)
#   backup-home.sh check            integridad + lectura del 5% (timer semanal)
#   backup-home.sh restore-test     restaura share/Archivo en una carpeta nueva y compara
#   backup-home.sh status           ultimo resultado
#   backup-home.sh accept-drop      acepta que share/Archivo tenga muchos menos archivos
#
# Los registros nunca llevan nombres de archivos: la salida de restic se
# descarta y solo se informan cantidades y codigos.
set -uo pipefail
umask 077

BACKUP=/mnt/backup
BACKUP_UUID=cbc2bb5e-9ce8-4ef2-bcd3-86c69dcdd0f1
WORKSPACE=/mnt/workspace
WORKSPACE_UUID=254f4c86-e057-4875-8d10-4cc952614056
SHARE=$WORKSPACE/Downloads/share
ARCHIVO=$SHARE/Archivo
PRIVATE=(prsonal personal privado)   # se copian, pero no se cuentan ni se restauran en la prueba
MAX_DROP=20                          # % de caida de Archivo que frena la rotacion
MOUNT_WAIT=60                        # s de espera a los discos (el timer puede correr al iniciar sesion)

STATE=${XDG_STATE_HOME:-$HOME/.local/state}/backup-home
export RESTIC_REPOSITORY=$BACKUP/restic
export RESTIC_PASSWORD_FILE=${XDG_CONFIG_HOME:-$HOME/.config}/restic/password
# Nombre fijo: el hostname cambia y restic agrupa y rota por host
HOST=desktop

INCLUDE=(
    "$HOME/Documents" "$HOME/Desktop" "$HOME/ObsidianVaults" "$HOME/HyprVictari"
    "$HOME/.ssh" "$HOME/.gnupg" "$HOME/.config" "$HOME/.local/share"
    "$SHARE" "$WORKSPACE/Downloads/Warpinator/savesds"
)
# Ancladas a $HOME: share va completa (salvo .stversions, restic ya versiona)
EXCLUDE=(
    "$SHARE/.stversions"
    "$HOME/.local/share/lote-ia/venv"
    "$HOME/.local/share/lote-ia/modelos"
    "$HOME/.local/share/Steam"
    "$HOME/.local/share/umu"
    "$HOME/.local/share/NuGet"
    "$HOME/.local/share/cursor-agent"
    "$HOME/.local/share/claude"
    "$HOME/**/node_modules"
    "$HOME/.config/**/Cache"
    "$HOME/.config/**/Code Cache"
    "$HOME/.config/**/GPUCache"
    "$HOME/.config/**/CacheStorage"
    "$HOME/.config/**/ShaderCache"
    "$HOME/.config/**/GrShaderCache"
    "$HOME/.config/**/DawnGraphiteCache"
    "$HOME/.config/**/DawnWebGPUCache"
)

log()    { printf '%s\n' "$*"; }
result() { printf '%s %s\n' "$(date '+%F %T')" "$*" >"$STATE/last-result"; log "$*"; }
notify() { command -v notify-send >/dev/null && notify-send -a Backup -u "$1" "Backup" "$2" 2>/dev/null; return 0; }
die()    { result "ERROR: $*"; notify critical "$*"; exit 1; }

# El UUID evita copiar a (o desde) otra cosa montada en el mismo lugar
mounted() { [[ $(findmnt -rno UUID --mountpoint "$1" 2>/dev/null) == "$2" ]]; }
need_mount() {
    local i
    for (( i = 0; ; i += 5 )); do
        mounted "$1" "$2" && return 0
        (( i >= MOUNT_WAIT )) && die "$1 no esta montado o no es el disco esperado: no se copio ni se borro nada"
        sleep 5
    done
}

need_repo() {
    command -v restic >/dev/null || die "restic no esta instalado"
    [[ -s $RESTIC_PASSWORD_FILE && -f $RESTIC_REPOSITORY/config ]] || die "falta crear el repositorio: backup-home.sh init"
}

take_lock() {
    exec 9>"$STATE/lock"
    flock -w 3600 9 || die "hay otro backup corriendo hace mas de una hora"
    restic unlock >/dev/null 2>&1   # solo saca locks viejos (apagado a mitad de copia)
}

count_archivo() {
    local p=() n
    for n in "${PRIVATE[@]}"; do p+=(-name "$n" -o); done
    find "$ARCHIVO" \( "${p[@]}" -false \) -prune -o -type f -printf . 2>/dev/null | wc -c
}

cmd_init() {
    need_mount "$BACKUP" "$BACKUP_UUID"
    command -v restic >/dev/null || die "restic no esta instalado"
    [[ -e $RESTIC_REPOSITORY/config ]] && { log "El repositorio ya existe: no hago nada."; exit 1; }
    if [[ ! -s $RESTIC_PASSWORD_FILE ]]; then
        local a b
        log "Sin esta contraseña el backup no se puede recuperar: guardala tambien fuera de esta PC."
        read -rsp "Contraseña nueva: " a; echo
        read -rsp "Repetila: " b; echo
        [[ $a == "$b" ]] || { log "No coinciden."; exit 1; }
        (( ${#a} >= 12 )) || { log "Muy corta: minimo 12 caracteres."; exit 1; }
        mkdir -p "${RESTIC_PASSWORD_FILE%/*}"
        printf '%s\n' "$a" >"$RESTIC_PASSWORD_FILE"
    fi
    restic init >/dev/null || die "restic init fallo"
    result "repositorio creado"
}

cmd_run() {
    local now ref=0 drop=0 rc summary paths=() p args=()
    need_mount "$WORKSPACE" "$WORKSPACE_UUID"
    need_mount "$BACKUP" "$BACKUP_UUID"
    need_repo
    now=$(count_archivo)
    (( now > 0 )) || die "share/Archivo esta vacio o no existe: no se copio ni se borro nada"
    take_lock

    [[ -s $STATE/archivo-count ]] && ref=$(<"$STATE/archivo-count")
    (( now * 100 < ref * (100 - MAX_DROP) )) && drop=1

    for p in "${INCLUDE[@]}"; do
        if [[ -e $p ]]; then paths+=("$p"); else log "aviso: no existe la ruta incluida $p"; fi
    done
    for p in "${EXCLUDE[@]}"; do args+=(--exclude "$p"); done

    summary=$(restic backup --json --quiet --host "$HOST" --tag home --group-by host,tags \
        --one-file-system "${args[@]}" "${paths[@]}" 2>/dev/null | grep '"message_type":"summary"'
        exit "${PIPESTATUS[0]}")
    rc=$?
    # 0 = completa; 3 = copia hecha, pero algun archivo no se pudo leer
    (( rc == 0 || rc == 3 )) || die "restic backup fallo (codigo $rc): no se borraron versiones viejas"
    date +%s >"$STATE/last-ok"
    summary=$(jq -r '"\(.total_files_processed) archivos, \(.files_new) nuevos, \(.files_changed) cambiados, \((.data_added_packed // .data_added) / 1048576 | floor) MiB agregados"' <<<"$summary" 2>/dev/null)

    if (( rc == 3 )); then
        result "PARCIAL: $summary; hubo archivos que no se pudieron leer, no se borraron versiones viejas"
        notify normal "Copia hecha, pero algunos archivos no se pudieron leer."
        return 0
    fi
    if (( drop )); then
        result "ATENCION: $summary; share/Archivo bajo de $ref a $now archivos, no se borraron versiones viejas (si es correcto: backup-home.sh accept-drop)"
        notify critical "share/Archivo bajo de $ref a $now archivos. La copia se hizo y no se borraron versiones viejas."
        return 0
    fi
    printf '%s\n' "$now" >"$STATE/archivo-count"
    if [[ -e $STATE/check-failed ]]; then
        result "ATENCION: $summary; la ultima verificacion fallo, no se borraron versiones viejas"
        return 0
    fi
    restic forget --quiet --host "$HOST" --tag home --group-by host,tags \
        --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune >/dev/null 2>&1 ||
        die "la copia se hizo ($summary), pero fallo la rotacion"
    result "ok: $summary"
}

cmd_check() {
    need_mount "$BACKUP" "$BACKUP_UUID"
    need_repo
    take_lock
    # check-failed queda hasta que una verificacion pase, y mientras tanto no se rota
    restic check --read-data-subset=5% >/dev/null 2>&1 ||
        { date '+%F %T' >"$STATE/check-failed"; die "restic check fallo: el repositorio puede estar dañado"; }
    rm -f "$STATE/check-failed"
    date +%s >"$STATE/last-check"
    log "ok: integridad verificada"
}

cmd_restore_test() {
    local dir args=() n f ok=0 changed=0 missing=0
    need_mount "$BACKUP" "$BACKUP_UUID"
    need_mount "$WORKSPACE" "$WORKSPACE_UUID"
    need_repo
    take_lock
    mkdir -p "$HOME/.cache"
    dir=$(mktemp -d "$HOME/.cache/backup-restore-test.XXXXXX") || die "no pude crear la carpeta de prueba"
    # shellcheck disable=SC2064
    trap "rm -rf -- '$dir'" EXIT
    for n in "${PRIVATE[@]}"; do args+=(--exclude "$n"); done
    restic restore "latest:$ARCHIVO" --host "$HOST" --tag home --target "$dir" "${args[@]}" >/dev/null 2>&1 ||
        die "la restauracion de prueba fallo"
    while IFS= read -r -d '' f; do
        if [[ ! -f $ARCHIVO/$f ]]; then missing=$((missing + 1))
        elif [[ $(sha256sum <"$dir/$f") == "$(sha256sum <"$ARCHIVO/$f")" ]]; then ok=$((ok + 1))
        else changed=$((changed + 1)); fi
    done < <(find "$dir" -type f -printf '%P\0')
    log "restaurados: $((ok + changed + missing)); identicos: $ok; distintos: $changed; ya no estan en el original: $missing"
    (( ok > 0 && changed == 0 ))
}

cmd_status() {
    [[ -s $STATE/last-result ]] && cat "$STATE/last-result" || log "todavia no corrio"
    [[ -s $STATE/last-check ]] && log "ultima verificacion: $(date -d "@$(<"$STATE/last-check")" '+%F %T')"
    return 0
}

cmd_accept_drop() {
    need_mount "$WORKSPACE" "$WORKSPACE_UUID"
    count_archivo >"$STATE/archivo-count"
    log "nueva referencia: $(<"$STATE/archivo-count") archivos"
}

mkdir -p "$STATE" || exit 1
case ${1-} in
    init)         cmd_init ;;
    run)          cmd_run ;;
    check)        cmd_check ;;
    restore-test) cmd_restore_test ;;
    status)       cmd_status ;;
    accept-drop)  cmd_accept_drop ;;
    *)            sed -n '2,8s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
