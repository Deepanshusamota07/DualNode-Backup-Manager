#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.env"
LOCAL_BACKUP_DIR="$SCRIPT_DIR/backups"
ARCHIVE_NAME="latest_backup.tar.gz"
LOG_FILE="$SCRIPT_DIR/backup.log"

mkdir -p "$LOCAL_BACKUP_DIR"

# --- Colors ---
RESET="\e[0m"
BOLD="\e[1m"
DIM="\e[2m"
CYAN="\e[38;5;51m"
MAGENTA="\e[38;5;201m"
BLUE="\e[38;5;39m"
GREEN="\e[38;5;46m"
YELLOW="\e[38;5;226m"
RED="\e[38;5;196m"
GRAY="\e[38;5;244m"

load_config() {
    if [[ -f "$CONFIG_FILE" ]]; then
        source "$CONFIG_FILE"
    else
        SOURCE_DIR="$SCRIPT_DIR/test_data"
        REMOTE_USER=""
        REMOTE_IP=""
        REMOTE_DIR="/tmp/dualnode_backups"
        save_config
    fi
}

save_config() {
    cat <<EOF > "$CONFIG_FILE"
SOURCE_DIR="$SOURCE_DIR"
REMOTE_USER="$REMOTE_USER"
REMOTE_IP="$REMOTE_IP"
REMOTE_DIR="$REMOTE_DIR"
EOF
}

log_msg() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

spinner() {
    local pid=$1
    local msg=$2
    local spin='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    local i=0
    tput civis 2>/dev/null
    while kill -0 "$pid" 2>/dev/null; do
        i=$(( (i+1) % 10 ))
        printf "\r  ${CYAN}${spin:$i:1}${RESET} ${BOLD}%s${RESET}" "$msg"
        sleep 0.1
    done
    wait "$pid"
    local exit_code=$?
    tput cnorm 2>/dev/null
    if [[ $exit_code -eq 0 ]]; then
        printf "\r  ${GREEN}✔${RESET} %s ${GREEN}[DONE]${RESET}          \n" "$msg"
    else
        printf "\r  ${RED}✘${RESET} %s ${RED}[FAILED]${RESET}        \n" "$msg"
    fi
    return $exit_code
}

check_remote_status() {
    if [[ -z "$REMOTE_IP" ]]; then
        echo -e "${GRAY}○ NOT SET${RESET}"
    elif ping -c 1 -W 1 "$REMOTE_IP" &>/dev/null; then
        echo -e "${GREEN}● ONLINE${RESET}"
    else
        echo -e "${RED}● OFFLINE${RESET}"
    fi
}

get_cron_status() {
    local cron_entry
    cron_entry=$(crontab -l 2>/dev/null | grep "$SCRIPT_DIR/backup_manager.sh")
    if [[ -n "$cron_entry" ]]; then
        local sched
        sched=$(echo "$cron_entry" | awk '{print $1" "$2" "$3" "$4" "$5}')
        echo -e "${GREEN}● ACTIVE${RESET} ${DIM}($sched)${RESET}"
    else
        echo -e "${YELLOW}○ OFF (Manual)${RESET}"
    fi
}

draw_banner() {
    clear
    echo -e "${CYAN}${BOLD}"
    cat << "EOF"
   ╔══════════════════════════════════════════════════════════════════════════╗
   ║   ██████╗ ██╗   ██╗ █████╗ ██╗     ███╗   ██╗ ██████╗ ██████╗ ███████╗   ║
   ║   ██╔══██╗██║   ██║██╔══██╗██║     ████╗  ██║██╔═══██╗██╔══██╗██╔════╝   ║
   ║   ██║  ██║██║   ██║███████║██║     ██╔██╗ ██║██║   ██║██║  ██║█████╗     ║
   ║   ██║  ██║██║   ██║██╔══██║██║     ██║╚██╗██║██║   ██║██║  ██║██╔══╝     ║
   ║   ██████╔╝╚██████╔╝██║  ██║███████╗██║ ╚████║╚██████╔╝██████╔╝███████╗   ║
   ║   ╚═════╝  ╚═════╝ ╚═╝  ╚═╝╚══════╝╚═╝  ╚═══╝ ╚═════╝ ╚═════╝ ╚══════╝   ║
   ║                    DUALNODE BACKUP & RECOVERY MANAGER                    ║
   ╚══════════════════════════════════════════════════════════════════════════╝
EOF
    echo -e "${RESET}"
}

draw_dashboard() {
    draw_banner
    local rem_status cron_status
    rem_status=$(check_remote_status)
    cron_status=$(get_cron_status)

    echo -e "  ${BOLD}${BLUE}┌─ SYSTEM STATUS ──────────────────────────────────────────────────────────┐${RESET}"
    printf "  ${BLUE}│${RESET} ${GRAY}%-18s${RESET} %-53s ${BLUE}│${RESET}\n" "Folder to Backup:" "$SOURCE_DIR"
    printf "  ${BLUE}│${RESET} ${GRAY}%-18s${RESET} %-62b ${BLUE}│${RESET}\n" "Backup Mode     :" "${CYAN}Overwrite Previous Backup${RESET}"
    printf "  ${BLUE}│${RESET} ${GRAY}%-18s${RESET} %-62b ${BLUE}│${RESET}\n" "Auto Schedule   :" "$cron_status"
    echo -e "  ${BLUE}├──────────────────────────────────────────────────────────────────────────┤${RESET}"
    printf "  ${BLUE}│${RESET} ${GRAY}%-18s${RESET} %-34s %b ${BLUE}│${RESET}\n" "Machine 1 (This) :" "$LOCAL_BACKUP_DIR" "${GREEN}● READY${RESET}"
    printf "  ${BLUE}│${RESET} ${GRAY}%-18s${RESET} %-34s %b ${BLUE}│${RESET}\n" "Machine 2 (Remote):" "${REMOTE_USER:-unset}@${REMOTE_IP:-0.0.0.0}" "$rem_status"
    echo -e "  ${BOLD}${BLUE}└──────────────────────────────────────────────────────────────────────────┘${RESET}"
    echo ""
}

# --- 1. Run Backup (Overwrites previous on both laptops) ---
create_local_backup() (
    local staged_archive
    staged_archive=$(mktemp "$LOCAL_BACKUP_DIR/.${ARCHIVE_NAME}.XXXXXX") || return 1
    trap 'rm -f -- "$staged_archive"' EXIT

    # Keep the last good archive until its replacement is complete and readable.
    tar -czf "$staged_archive" -C "$(dirname "$SOURCE_DIR")" "$(basename "$SOURCE_DIR")" &&
        tar -tzf "$staged_archive" >/dev/null &&
        mv -fT -- "$staged_archive" "$TARGET_FILE"
)

# Quote a path for the remote shell (including spaces and literal apostrophes).
remote_quote() {
    printf "'%s'" "${1//\'/\'\\\'\'}"
}

send_remote_backup() (
    local host="$REMOTE_USER@$REMOTE_IP"
    local remote_stage=""
    local remote_target="$REMOTE_DIR/$ARCHIVE_NAME"
    local -a ssh_options=(-o ConnectTimeout=5)
    [[ "$1" == "yes" ]] || ssh_options+=(-o BatchMode=yes)

    # A unique temporary file in the destination directory keeps the final rename
    # on the same filesystem. A failed upload never overwrites the good copy.
    trap 'if [[ -n "$remote_stage" ]]; then
        ssh "${ssh_options[@]}" "$host" "rm -f -- $(remote_quote "$remote_stage")" >/dev/null 2>&1 || true
    fi' EXIT
    remote_stage=$(ssh "${ssh_options[@]}" "$host" \
        "mkdir -p -- $(remote_quote "$REMOTE_DIR") && mktemp -- $(remote_quote "$REMOTE_DIR/.${ARCHIVE_NAME}.XXXXXX")") || return 1
    [[ -n "$remote_stage" ]] || return 1

    scp -q "${ssh_options[@]}" "$TARGET_FILE" "$host:$remote_stage" &&
        ssh "${ssh_options[@]}" "$host" \
            "tar -tzf $(remote_quote "$remote_stage") >/dev/null && mv -fT -- $(remote_quote "$remote_stage") $(remote_quote "$remote_target")" || return 1
    remote_stage=""
)

run_backup() {
    load_config
    local interactive=$1
    local result=0

    if [[ "$interactive" == "yes" ]]; then
        draw_banner
        echo -e "  ${MAGENTA}${BOLD}◈ RUNNING BACKUP ON BOTH LAPTOPS${RESET}\n"
    fi

    if [[ ! -d "$SOURCE_DIR" ]]; then
        log_msg "ERROR: Folder $SOURCE_DIR not found."
        [[ "$interactive" == "yes" ]] && echo -e "  ${RED}✘ Source folder not found!${RESET}" && sleep 2
        return 1
    fi

    # Replace the local backup only when a new valid archive is ready.
    local TARGET_FILE="$LOCAL_BACKUP_DIR/$ARCHIVE_NAME"

    if [[ "$interactive" == "yes" ]]; then
        create_local_backup &
        spinner $! "Machine 1: Creating and verifying local backup" || result=1
    else
        create_local_backup || result=1
    fi
    if [[ $result -ne 0 ]]; then
        log_msg "FAILED: Local backup creation or verification failed; previous archive left in place."
        if [[ "$interactive" == "yes" ]]; then
            read -p $'\n  Local backup failed. Press [Enter] to go back...'
        fi
        return 1
    fi
    log_msg "SUCCESS: Machine 1 backup verified and replaced: $TARGET_FILE"

    # Upload to a temporary file and verify it before replacing Machine 2's backup.
    if [[ -n "$REMOTE_IP" && -n "$REMOTE_USER" ]]; then
        if [[ "$interactive" == "yes" ]]; then
            send_remote_backup "$interactive" &
            if spinner $! "Machine 2: Sending backup to $REMOTE_IP"; then
                log_msg "SUCCESS: Backed up to Machine 2 ($REMOTE_IP)"
            else
                log_msg "FAILED: Could not send to Machine 2 ($REMOTE_IP)"
                result=1
            fi
        else
            if send_remote_backup "$interactive"; then
                log_msg "AUTO SUCCESS: Backed up to Machine 2 ($REMOTE_IP)"
            else
                log_msg "AUTO FAILED: Machine 2 ($REMOTE_IP)"
                result=1
            fi
        fi
    else
        [[ "$interactive" == "yes" ]] && echo -e "  ${YELLOW}⚠ Machine 2 IP not configured yet (Option 2).${RESET}"
    fi

    [[ "$interactive" == "yes" ]] && read -p $'\n  Press [Enter] to go back...'
    return "$result"
}

# --- 2. Configure Remote Laptop IP & SSH ---
configure_remote() {
    draw_banner
    echo -e "  ${MAGENTA}${BOLD}◈ SET REMOTE LAPTOP IP & FOLDER${RESET}"
    echo -e "  ${DIM}(Press Enter to keep the current value in brackets)${RESET}\n"

    read -e -p "  $(echo -e "${CYAN}▸${RESET} Folder to Backup [${BOLD}$SOURCE_DIR${RESET}]: ")" input_src
    SOURCE_DIR="${input_src:-$SOURCE_DIR}"

    echo -e "\n  ${BLUE}${BOLD}── Second Laptop Details ──${RESET}"
    read -e -p "  $(echo -e "${CYAN}▸${RESET} Second Laptop Username [${BOLD}$REMOTE_USER${RESET}]: ")" input_user
    REMOTE_USER="${input_user:-$REMOTE_USER}"

    read -e -p "  $(echo -e "${CYAN}▸${RESET} Second Laptop IP Address [${BOLD}$REMOTE_IP${RESET}]: ")" input_ip
    REMOTE_IP="${input_ip:-$REMOTE_IP}"

    read -e -p "  $(echo -e "${CYAN}▸${RESET} Backup Folder on 2nd Laptop [${BOLD}$REMOTE_DIR${RESET}]: ")" input_dir
    REMOTE_DIR="${input_dir:-$REMOTE_DIR}"

    save_config
    echo -e "\n  ${GREEN}✔ Settings saved!${RESET}"

    if [[ -n "$REMOTE_IP" && -n "$REMOTE_USER" ]]; then
        echo ""
        read -p "  $(echo -e "${YELLOW}▸${RESET} Setup passwordless login with $REMOTE_IP now? (y/n): ")" do_ssh
        if [[ "$do_ssh" == "y" || "$do_ssh" == "Y" ]]; then
            [[ ! -f "$HOME/.ssh/id_rsa.pub" ]] && ssh-keygen -t rsa -b 2048 -N "" -f "$HOME/.ssh/id_rsa" >/dev/null
            echo -e "  ${DIM}(Type 'yes' and enter the 2nd laptop's password when asked)${RESET}"
            ssh-copy-id "$REMOTE_USER@$REMOTE_IP"
        fi
    fi
    sleep 1
}

# --- 3. Set Automation Schedule ---
configure_automation() {
    draw_banner
    echo -e "  ${MAGENTA}${BOLD}◈ SET AUTOMATIC BACKUP TIMER${RESET}\n"
    echo -e "  ${CYAN}[1]${RESET} Every 1 Minute  ${DIM}(Best for live demo)${RESET}"
    echo -e "  ${CYAN}[2]${RESET} Every 5 Minutes"
    echo -e "  ${CYAN}[3]${RESET} Every 1 Hour"
    echo -e "  ${CYAN}[4]${RESET} Custom Cron Time"
    echo -e "  ${RED}[5]${RESET} Turn Off Automation\n"

    read -p "  $(echo -e "${CYAN}▸${RESET} Choose option [1-5]: ")" cron_choice

    case $cron_choice in
        1) CRON_EXPR="* * * * *" ;;
        2) CRON_EXPR="*/5 * * * *" ;;
        3) CRON_EXPR="0 * * * *" ;;
        4) read -p "  $(echo -e "${CYAN}▸${RESET} Enter cron schedule (e.g. '*/10 * * * *'): ")" CRON_EXPR ;;
        5)
            crontab -l 2>/dev/null | grep -v "$SCRIPT_DIR/backup_manager.sh" | crontab -
            echo -e "\n  ${YELLOW}● Automation turned off.${RESET}"
            sleep 1.2
            return
            ;;
        *) echo -e "\n  ${RED}Invalid choice.${RESET}"; sleep 1; return ;;
    esac

    JOB="$CRON_EXPR $SCRIPT_DIR/backup_manager.sh --auto"
    (crontab -l 2>/dev/null | grep -v "$SCRIPT_DIR/backup_manager.sh"; echo "$JOB") | crontab -
    echo -e "\n  ${GREEN}✔ Automation active: ${BOLD}$CRON_EXPR${RESET}"
    sleep 1.5
}

# --- 4. Retrieve Data (If System Corrupts) ---
retrieve_backup() {
    load_config
    draw_banner
    echo -e "  ${MAGENTA}${BOLD}◈ RECOVER DATA FROM BACKUP${RESET}\n"

    RESTORE_DIR="$SCRIPT_DIR/recovered_data"
    TEMP_ARCHIVE="/tmp/$ARCHIVE_NAME"
    mkdir -p "$RESTORE_DIR"

    local source_used=""

    # Try pulling from 2nd Laptop first (in case this laptop got corrupted)
    if [[ -n "$REMOTE_IP" ]]; then
        scp -q -o ConnectTimeout=5 "$REMOTE_USER@$REMOTE_IP:$REMOTE_DIR/$ARCHIVE_NAME" "$TEMP_ARCHIVE" 2>/dev/null &
        if spinner $! "Pulling backup from 2nd Laptop ($REMOTE_IP)"; then
            source_used="2nd Laptop ($REMOTE_IP)"
        fi
    fi

    # Fallback to local backup if 2nd laptop is offline
    if [[ -z "$source_used" && -f "$LOCAL_BACKUP_DIR/$ARCHIVE_NAME" ]]; then
        cp "$LOCAL_BACKUP_DIR/$ARCHIVE_NAME" "$TEMP_ARCHIVE"
        echo -e "  ${YELLOW}⚠ 2nd Laptop offline. Recovering from local backup copy.${RESET}"
        source_used="Local Backup"
    fi

    if [[ -n "$source_used" ]]; then
        tar -xzf "$TEMP_ARCHIVE" -C "$RESTORE_DIR" &
        spinner $! "Restoring your files"
        rm -f "$TEMP_ARCHIVE"
        log_msg "RECOVERED data from $source_used into $RESTORE_DIR"
        echo -e "\n  ${GREEN}${BOLD}✔ Data recovered from $source_used into:${RESET}"
        echo -e "    ${CYAN}$RESTORE_DIR${RESET}"
    else
        echo -e "\n  ${RED}${BOLD}✘ No backup found on 2nd Laptop or locally!${RESET}"
    fi

    read -p $'\n  Press [Enter] to go back...'
}

# --- Main Loop ---
load_config

if [[ "$1" == "--auto" ]]; then
    run_backup "no"
    exit $?
fi

while true; do
    draw_dashboard
    echo -e "  ${BOLD}MENU OPTIONS${RESET}"
    echo -e "  ${CYAN}[1]${RESET} ${BOLD}Backup Now${RESET}             ${DIM}(Saves & overwrites on both laptops)${RESET}"
    echo -e "  ${CYAN}[2]${RESET} Set 2nd Laptop IP      ${DIM}(Configure IP & passwordless login)${RESET}"
    echo -e "  ${CYAN}[3]${RESET} Set Auto Schedule      ${DIM}(Automate backup timer)${RESET}"
    echo -e "  ${MAGENTA}[4]${RESET} ${BOLD}Recover Lost Data${RESET}      ${DIM}(Restore files if system corrupts)${RESET}"
    echo -e "  ${RED}[5]${RESET} Exit\n"

    read -p "  $(echo -e "${CYAN}${BOLD}dualnode@backup:~$${RESET} ")" choice

    case $choice in
        1) run_backup "yes" ;;
        2) configure_remote ;;
        3) configure_automation ;;
        4) retrieve_backup ;;
        5) clear; exit 0 ;;
        *) echo -e "  ${RED}Invalid option.${RESET}"; sleep 0.7 ;;
    esac
done
