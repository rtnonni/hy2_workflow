# hy2w | hysteria2 client workflow

Bash script for managing Hysteria2 clients with automatic config generation and QR codes.

## Features

- ✅ Create new clients with auto-generated 64-character passwords
- ✅ Delete clients with server config cleanup
- ✅ List all registered clients
- ✅ Display client details with URI and QR code in terminal
- ✅ Automatic server config updates
- ✅ Automatic config backups before changes
- ✅ Hysteria2 service restart after modifications

## Requirements

**OS:** Debian/Ubuntu-based distributions

**Privileges:** root (sudo)

**Dependencies:** Automatically installed by script

- jq for JSON parsing
- openssl for password generation
- python3 for YAML processing
- python3-yaml or pyyaml for config handling
- python3-qrcode or qrcode for QR code generation

If apt installation fails, script uses local venv as fallback.

## Installation

```bash
wget https://raw.githubusercontent.com/rtnonni/hy2_workflow/refs/heads/main/hy2w.sh
```

Script automatically installs required dependencies on first run.

## Usage

**Create new client:**
```bash
hy2w create username
```

Creates client with auto-generated 64-character password. Outputs URI and QR code to terminal.

**List all clients:**
```bash
hy2w list
```

Shows all registered clients with creation dates.

**Show client details:**
```bash
hy2w show username
```

Displays full client data: username, password, URI and QR code.

**Delete client:**
```bash
hy2w delete username
```

Deletes client, its config, and removes from server config.

**Help:**
```bash
hy2w help
```

Shows full command reference.

## Server Configuration

Script requires userpass authentication. Server config should looks like:

```yaml
listen: :443

acme:
  domains:
    - example.com
  email: admin@example.com
  disableOCSP: true

auth:
  type: userpass
  userpass:
    username1: password1
    username2: password2
```

Other authentication types will cause script to error and refuse operation.

## Client Format

**URI for applications (Hiddify, Nekoray, etc.):**
```
hysteria2://username:password@example.com:443?sni=example.com#username
```

Note: Uses username:password format, not just password.

**Client config file:**
```yaml
server: example.com:443
auth: username:password

tls:
  insecure: false
  sni: example.com

socks5:
  listen: 127.0.0.1:1080

http:
  listen: 127.0.0.1:8080
```

## Backups

All config changes are automatically backed up. Backups can be restored if needed.

## Logging

Installation errors are logged with last 100 lines showing exactly what failed.

## Examples

**Create two clients:**
```bash
hy2w create mobile
hy2w create laptop
```

**List all clients:**
```bash
hy2w list
```

**Display QR code for mobile client:**
```bash
hy2w show mobile
```

**Delete unused client:**
```bash
hy2w delete laptop
```

## Troubleshooting

**Error: "Only 'userpass' auth type is supported"**

Server config uses different authentication type. Update config to use auth: type: userpass.

**Script won't start**

Verify permissions and confirm sudo usage.

**Dependency installation fails**

Script tries apt first, then venv. Check installation logs for details if both fail.