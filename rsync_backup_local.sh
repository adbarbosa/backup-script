#!/bin/bash

START_TIME=$(date +%s)

# Carregar configurações do .env
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
if [ -f "$SCRIPT_DIR/.env" ]; then
    source "$SCRIPT_DIR/.env"
else
    echo "ERRO: Ficheiro .env não encontrado em $SCRIPT_DIR"

        if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
            "$SCRIPT_DIR/notify_zulip.sh" "ERROR" "Ficheiro .env não encontrado em $SCRIPT_DIR"
        fi
    exit 1
fi

SUBFOLDER="$1"
# Remove barras finais do subfolder se existirem
SUBFOLDER="${SUBFOLDER%/}"

if [ -n "$SUBFOLDER" ]; then
    START_MSG="Backup local a iniciar (Pasta: $SUBFOLDER)..."
else
    START_MSG="Backup local a iniciar (TOTAL)..."
fi

if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
    "$SCRIPT_DIR/notify_zulip.sh" "START" "$START_MSG"
fi

if [ -n "$SUBFOLDER" ]; then
    SOURCE="${SOURCE_PATH}${SUBFOLDER}/"
    DEST="${RSYNC_DEST}/${SUBFOLDER}/"
    JOB_INFO="Partial Backup: $SUBFOLDER"
    LOG_SUFFIX="_${SUBFOLDER//\//_}"
else
    SOURCE="$SOURCE_PATH"
    DEST="$RSYNC_DEST"
    JOB_INFO="Full Backup"
    LOG_SUFFIX=""
fi

# Garante que o diretório de logs existe
LOG_DIR=$(dirname "$RSYNC_LOG_FILE")
mkdir -p "$LOG_DIR"

RUN_DATE=$(date +%Y-%m-%d_%H-%M-%S) || exit 1
LOGFILE="${RSYNC_LOG_FILE%.*}_${RUN_DATE}${LOG_SUFFIX}.log"

# Cada execução guarda as versões anteriores numa pasta própria.
# O nome original fica intacto mesmo que já ocupe 255 bytes.
BACKUP_ROOT="${RSYNC_DELETED_BASE_DIR:-$DEST/_ELIMINADOS}"
RUN_DIR="$BACKUP_ROOT/$RUN_DATE"
BACKUP_DIR="$RUN_DIR"
if [ -n "$RSYNC_DELETED_BASE_DIR" ] && [ -n "$SUBFOLDER" ]; then
    BACKUP_DIR="$RUN_DIR/$SUBFOLDER"
fi

# Converte a string do .env em array
IFS=' ' read -r -a REQUIRED_MOUNTS <<< "$REQUIRED_MOUNTS_LIST"

# Define quais mounts verificar
CHECK_MOUNTS=()
if [ -n "$SUBFOLDER" ]; then
    # Verifica se a subpasta é um dos mounts listados
    for mount in "${REQUIRED_MOUNTS[@]}"; do
        if [[ "$SUBFOLDER" == "$mount" ]] || [[ "$SUBFOLDER" == "$mount/"* ]]; then
             CHECK_MOUNTS+=("$mount")
        fi
    done
else
    CHECK_MOUNTS=("${REQUIRED_MOUNTS[@]}")
fi

# 1. Verifica se a NAS está montada (Origem)
# Usa SOURCE_PATH para verificar a raiz dos mounts
for mount in "${CHECK_MOUNTS[@]}"; do
    if ! mountpoint -q "${SOURCE_PATH}${mount}"; then
        MSG="ERRO - A pasta de origem '${mount}' não está montada em ${SOURCE_PATH}. Abortando."
        echo "$(date): $MSG" | tee -a "$LOGFILE"
        if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
            "$SCRIPT_DIR/notify_zulip.sh" "ERROR" "Rsync Local ($JOB_INFO): $MSG"
        fi
        exit 1
    fi
done

# 2. Verifica se o disco externo está montado (Segurança)
# Se LOCAL_MOUNT_POINT estiver definido, verifica ele. 
if [ -n "$LOCAL_MOUNT_POINT" ]; then
    if ! mountpoint -q "$LOCAL_MOUNT_POINT"; then
       MSG="ERRO - O disco local ($LOCAL_MOUNT_POINT) não está montado. Abortando para evitar escrita na raiz."
       echo "$(date): $MSG" | tee -a "$LOGFILE"
       if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
          "$SCRIPT_DIR/notify_zulip.sh" "ERROR" "Rsync Local: $MSG"
       fi
       exit 1
    fi
fi

# Uma colisão na pasta datada nunca deve sobrescrever versões anteriores.
if ! {
    mkdir -p -- "$DEST" "$BACKUP_ROOT" &&
    mkdir -- "$RUN_DIR" &&
    mkdir -p -- "$BACKUP_DIR"
} 2>> "$LOGFILE"; then
    MSG="ERRO - Não foi possível criar o destino ou a pasta de versões ($BACKUP_DIR)."
    echo "$(date) $MSG" | tee -a "$LOGFILE" >&2
    if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
        "$SCRIPT_DIR/notify_zulip.sh" "ERROR" "Rsync Local ($JOB_INFO) $MSG"
    fi
    exit 1
fi

echo "--- Início Backup Local (Rsync): $(date) ---" >> "$LOGFILE"
echo "Origem: $SOURCE" >> "$LOGFILE"
echo "Destino: $DEST" >> "$LOGFILE"
echo "Lixeira: $BACKUP_DIR" >> "$LOGFILE"

# Executa o rsync
# -a: archive mode (preserva permissões, datas, donos, grupos, etc)
# -v: verbose (detalhes no log)
# --delete: apaga no destino ficheiros que já não existem na origem (Sync/Espelho)

/usr/bin/rsync -av --delete \
    --backup --backup-dir="$BACKUP_DIR" \
    --exclude "_ELIMINADOS" \
    --log-file="$LOGFILE" \
    "$SOURCE" "$DEST" 2>> "$LOGFILE"
RSYNC_STATUS=$?

# Verifica o estado de saída do rsync
if [ "$RSYNC_STATUS" -eq 0 ]; then
    echo "--- Sucesso: $(date) ---" >> "$LOGFILE"
    
    END_TIME=$(date +%s)
    ELAPSED=$(( END_TIME - START_TIME ))
    DURATION="$((ELAPSED / 3600))h $(((ELAPSED / 60) % 60))m $((ELAPSED % 60))s"

    if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
        "$SCRIPT_DIR/notify_zulip.sh" "SUCCESS" "Rsync Local concluído com sucesso em $DURATION."
    fi
else
    echo "--- FALHA: $(date) - Ocorreram erros no rsync (código $RSYNC_STATUS) ---" >> "$LOGFILE"

    END_TIME=$(date +%s)
    ELAPSED=$(( END_TIME - START_TIME ))
    DURATION="$((ELAPSED / 3600))h $(((ELAPSED / 60) % 60))m $((ELAPSED % 60))s"

    if [ -x "$SCRIPT_DIR/notify_zulip.sh" ]; then
        "$SCRIPT_DIR/notify_zulip.sh" "ERROR" "Rsync Local falhou após $DURATION. Verifique o log em $LOGFILE"
    fi
fi

exit "$RSYNC_STATUS"
