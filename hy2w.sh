#!/bin/bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="${SCRIPT_DIR}/.venv"
BACKUP_DIR="${SCRIPT_DIR}/.backups"
LOG_FILE="${SCRIPT_DIR}/.install.log"
PASSWD_LENGTH=64

CONFIG_FILE="/etc/hysteria/config.yaml"
CLIENTS_DIR="/etc/hysteria/clients"

log_error() {
    echo "$1" | tee -a "$LOG_FILE"
}

log_info() {
    echo "$1" | tee -a "$LOG_FILE"
}

show_error_log() {
    echo ""
    echo "❌ Installation failed. Last 100 lines of log:"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    tail -100 "$LOG_FILE" 2>/dev/null || echo "No log file found"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "Log saved at: $LOG_FILE"
}

check_distro() {
    if [[ ! -f /etc/os-release ]]; then
        log_error "❌ Cannot determine OS"
        exit 1
    fi
    
    . /etc/os-release
    
    if [[ ! "$ID_LIKE" =~ debian ]] && [[ "$ID" != "debian" ]] && [[ "$ID" != "ubuntu" ]]; then
        log_error "❌ This script requires Debian/Ubuntu-based distribution"
        exit 1
    fi
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "❌ This script must be run as root"
        exit 1
    fi
}

check_python_package() {
    python3 -c "import $1" 2>/dev/null
}

install_apt_deps() {
    log_info "📦 Trying apt installation..."
    
    apt-get update -qq 2>&1 | tee -a "$LOG_FILE" || return 1
    apt-get install -y -qq jq openssl python3 python3-yaml 2>&1 | tee -a "$LOG_FILE" || return 1
    apt-get install -y -qq python3-qrcode 2>&1 | tee -a "$LOG_FILE" || return 1
    
    log_info "✓ apt packages installed"
    return 0
}

install_venv_deps() {
    log_info "📦 Setting up venv as fallback..."
    
    mkdir -p "$SCRIPT_DIR"
    
    python3 -m venv "$VENV_DIR" 2>&1 | tee -a "$LOG_FILE" || return 1
    "$VENV_DIR/bin/pip" install -q qrcode pyyaml 2>&1 | tee -a "$LOG_FILE" || return 1
    
    log_info "✓ venv setup complete"
    return 0
}

setup_dependencies() {
    log_info "🔍 Checking dependencies..."
    
    if ! command -v jq &>/dev/null; then
        log_info "  jq missing"
        apt_ok=0
    else
        log_info "  ✓ jq found"
        apt_ok=1
    fi
    
    if ! command -v openssl &>/dev/null; then
        log_info "  openssl missing"
        apt_ok=0
    else
        log_info "  ✓ openssl found"
    fi
    
    if ! command -v python3 &>/dev/null; then
        log_info "  python3 missing"
        apt_ok=0
    else
        log_info "  ✓ python3 found"
    fi
    
    if check_python_package yaml 2>/dev/null; then
        log_info "  ✓ pyyaml found"
    else
        log_info "  pyyaml missing"
        apt_ok=0
    fi
    
    if check_python_package qrcode 2>/dev/null; then
        log_info "  ✓ qrcode found"
    else
        log_info "  qrcode missing"
        apt_ok=0
    fi
    
    if [[ $apt_ok -eq 1 ]]; then
        log_info "✓ All dependencies present"
        PYTHON_CMD="python3"
        return 0
    fi
    
    log_info ""
    if install_apt_deps; then
        PYTHON_CMD="python3"
        return 0
    fi
    
    log_info ""
    if [[ ! -d "$VENV_DIR" ]]; then
        if install_venv_deps; then
            PYTHON_CMD="$VENV_DIR/bin/python3"
            return 0
        fi
    else
        PYTHON_CMD="$VENV_DIR/bin/python3"
        return 0
    fi
    
    show_error_log
    exit 1
}

check_auth_type() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "❌ Config not found: $CONFIG_FILE"
        exit 1
    fi
    
    local auth_type=$("$PYTHON_CMD" << PYTHON
import yaml
with open("$CONFIG_FILE", 'r') as f:
    config = yaml.safe_load(f)
print(config.get('auth', {}).get('type', 'none'))
PYTHON
)
    
    if [[ "$auth_type" != "userpass" ]]; then
        log_error "❌ Only 'userpass' auth type is supported"
        log_error "Current auth type: $auth_type"
        log_error "Please update config to use: auth: type: userpass"
        exit 1
    fi
}

parse_server_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "❌ Config not found: $CONFIG_FILE"
        exit 1
    fi
    
    PORT=$(grep -E '^listen:' "$CONFIG_FILE" | grep -oE '[0-9]+' | head -1)
    if [[ -z "$PORT" ]]; then
        PORT=443
    fi
    
    DOMAIN=$(grep -A 3 'acme:' "$CONFIG_FILE" | grep -A 2 'domains:' | grep -E '^\s*-\s' | head -1 | sed 's/^[[:space:]]*-[[:space:]]*//')
    
    if [[ -z "$DOMAIN" ]]; then
        log_error "❌ Could not parse DOMAIN from config"
        exit 1
    fi
}

backup_config() {
    mkdir -p "$BACKUP_DIR"
    local timestamp=$(date +%Y%m%d_%H%M%S)
    cp "$CONFIG_FILE" "$BACKUP_DIR/config.yaml.backup.$timestamp"
}

update_server_config() {
    local username="$1"
    local password="$2"
    
    backup_config
    
    "$PYTHON_CMD" << PYTHON
import yaml

config_file = "$CONFIG_FILE"
username = "$username"
password = "$password"

with open(config_file, 'r') as f:
    config = yaml.safe_load(f)

if 'auth' not in config:
    config['auth'] = {'type': 'userpass', 'userpass': {}}

if 'userpass' not in config['auth']:
    config['auth']['userpass'] = {}

config['auth']['userpass'][username] = password

with open(config_file, 'w') as f:
    yaml.dump(config, f, default_flow_style=False, sort_keys=False)
PYTHON
}

remove_from_server_config() {
    local username="$1"
    
    backup_config
    
    "$PYTHON_CMD" << PYTHON
import yaml

config_file = "$CONFIG_FILE"
username = "$username"

with open(config_file, 'r') as f:
    config = yaml.safe_load(f)

if 'auth' in config and 'userpass' in config['auth']:
    if username in config['auth']['userpass']:
        del config['auth']['userpass'][username]
        
        with open(config_file, 'w') as f:
            yaml.dump(config, f, default_flow_style=False, sort_keys=False)
PYTHON
}

reload_hysteria() {
    if systemctl is-active --quiet hysteria-server 2>/dev/null; then
        systemctl restart hysteria-server 2>/dev/null || true
        log_info "✓ Service restarted"
    fi
}

generate_password() {
    openssl rand -base64 $((PASSWD_LENGTH * 3 / 4)) | tr -d '\n' | head -c $PASSWD_LENGTH
}

generate_uri() {
    local username="$1"
    local password="$2"
    echo "hysteria2://${username}:${password}@${DOMAIN}:${PORT}?sni=${DOMAIN}#${username}"
}

generate_qr_terminal() {
    local text="$1"
    
    "$PYTHON_CMD" << PYTHON
import qrcode
qr = qrcode.QRCode(version=1, box_size=1, border=1)
qr.add_data('$text')
qr.make(fit=True)
qr.print_ascii(invert=True)
PYTHON
}

generate_client_config() {
    local username="$1"
    local password="$2"
    local config_path="$3"
    
    cat > "$config_path" << EOF
server: ${DOMAIN}:${PORT}
auth: ${username}:${password}

tls:
  insecure: false
  sni: ${DOMAIN}

socks5:
  listen: 127.0.0.1:1080

http:
  listen: 127.0.0.1:8080
EOF
    
    chmod 600 "$config_path"
}

print_client_info() {
    local username="$1"
    local password="$2"
    local uri="$3"
    
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "📱 Client: $username"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🔑 Username: $username"
    echo "🔐 Password: $password"
    echo ""
    echo "🔗 URI:"
    echo "$uri"
    echo ""
    echo "📄 Config: $CLIENTS_DIR/${username}.yaml"
    echo ""
    echo "🖼️  QR Code:"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    generate_qr_terminal "$uri"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
}

save_client_data() {
    local username="$1"
    local password="$2"
    local uri="$3"
    local json_file="$CLIENTS_DIR/.clients.json"
    
    if [[ ! -f "$json_file" ]]; then
        echo "{}" > "$json_file"
    fi
    
    jq --arg name "$username" \
       --arg pass "$password" \
       --arg uri "$uri" \
       --arg created "$(date -Iseconds)" \
       '.[$name] = {password: $pass, uri: $uri, created: $created}' \
       "$json_file" > "${json_file}.tmp" && mv "${json_file}.tmp" "$json_file"
}

delete_client() {
    local username="$1"
    local json_file="$CLIENTS_DIR/.clients.json"
    
    rm -f "$CLIENTS_DIR/${username}.yaml" 2>/dev/null || true
    
    if [[ -f "$json_file" ]]; then
        jq "del(.\"$username\")" "$json_file" > "${json_file}.tmp" && mv "${json_file}.tmp" "$json_file"
    fi
    
    remove_from_server_config "$username"
    reload_hysteria
    
    log_info "✓ Client deleted: $username"
}

list_clients() {
    local json_file="$CLIENTS_DIR/.clients.json"
    
    if [[ ! -f "$json_file" ]]; then
        echo "No clients found"
        return
    fi
    
    echo "📋 Registered Clients:"
    echo ""
    jq -r 'to_entries | .[] | "\(.key): created \(.value.created | split("T")[0])"' "$json_file" | nl
}

show_client() {
    local username="$1"
    local json_file="$CLIENTS_DIR/.clients.json"
    
    if [[ ! -f "$json_file" ]]; then
        log_error "❌ No clients found"
        exit 1
    fi
    
    local client_data=$(jq ".\"$username\"" "$json_file" 2>/dev/null)
    
    if [[ "$client_data" == "null" ]]; then
        log_error "❌ Client not found: $username"
        exit 1
    fi
    
    local password=$(echo "$client_data" | jq -r '.password')
    local uri=$(generate_uri "$username" "$password")
    
    print_client_info "$username" "$password" "$uri"
}

check_distro
check_root

> "$LOG_FILE"

setup_dependencies
check_auth_type

mkdir -p "$CLIENTS_DIR"
parse_server_config

case "${1:-help}" in
    create|new)
        if [[ -z "$2" ]]; then
            log_error "❌ Usage: $0 create <username>"
            exit 1
        fi
        
        USERNAME="$2"
        PASSWORD=$(generate_password)
        URI=$(generate_uri "$USERNAME" "$PASSWORD")
        
        generate_client_config "$USERNAME" "$PASSWORD" "$CLIENTS_DIR/${USERNAME}.yaml"
        save_client_data "$USERNAME" "$PASSWORD" "$URI"
        update_server_config "$USERNAME" "$PASSWORD"
        reload_hysteria
        print_client_info "$USERNAME" "$PASSWORD" "$URI"
        ;;
    
    delete|remove)
        if [[ -z "$2" ]]; then
            log_error "❌ Usage: $0 delete <username>"
            exit 1
        fi
        delete_client "$2"
        ;;
    
    list|ls)
        list_clients
        ;;
    
    show|info)
        if [[ -z "$2" ]]; then
            log_error "❌ Usage: $0 show <username>"
            exit 1
        fi
        show_client "$2"
        ;;
    
    help|--help|-h)
        cat << EOF
🚀 hy2_workflow
made by: rtnonni.cc

Usage: sudo $0 <command> [args]

Commands:
  create <username>  Create new client
  delete <username>  Delete client
  list               List all clients
  show <username>    Show client details & QR
  help               Show this help

Examples:
  sudo $0 create user1
  sudo $0 list
  sudo $0 show user1
  sudo $0 delete user1

Config: $CONFIG_FILE
Clients: $CLIENTS_DIR
Backups: $BACKUP_DIR
EOF
        ;;
    
    *)
        log_error "❌ Unknown command: $1"
        exit 1
        ;;
esac
