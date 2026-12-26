#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SECRETS_DIR="$REPO_ROOT/secrets"
AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/sops/age/keys.txt}"

# Mapping: encrypted filename under secrets/ -> decrypted repo path
declare -A SECRET_MAP=(
    ["signing.env.enc"]=".secrets/signing.env"
    ["release.keystore.enc"]=".secrets/release.keystore"
)

require_tools() {
    local missing=()
    for cmd in sops age age-keygen; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        cat >&2 <<EOF
error: missing required tools: ${missing[*]}
Install them on Arch Linux with:
  sudo pacman -S sops age
EOF
        exit 1
    fi
}

cmd_init() {
    require_tools
    if [[ -f "$AGE_KEY_FILE" ]]; then
        echo "Age key already exists at $AGE_KEY_FILE"
    else
        mkdir -p "$(dirname "$AGE_KEY_FILE")"
        age-keygen -o "$AGE_KEY_FILE"
        chmod 600 "$AGE_KEY_FILE"
        echo "Generated new age key at $AGE_KEY_FILE"
        echo "IMPORTANT: Copy this file to your other dev machine (~/.config/sops/age/keys.txt) and back it up!"
    fi

    local pubkey
    pubkey="$(age-keygen -y "$AGE_KEY_FILE")"
    cat > "$REPO_ROOT/.sops.yaml" <<EOF
creation_rules:
  - path_regex: ^secrets/.*\.enc$
    age: $pubkey
EOF
    echo "Updated .sops.yaml with public key: ${pubkey:0:16}..."
}

cmd_pull() {
    require_tools
    if [[ ! -f "$AGE_KEY_FILE" ]]; then
        echo "error: age key not found at $AGE_KEY_FILE" >&2
        echo "Copy your key from your other machine or run: scripts/secrets.sh init" >&2
        exit 1
    fi
    export SOPS_AGE_KEY_FILE="$AGE_KEY_FILE"

    local count=0
    for enc_name in "${!SECRET_MAP[@]}"; do
        local enc_path="$SECRETS_DIR/$enc_name"
        local out_path="$REPO_ROOT/${SECRET_MAP[$enc_name]}"
        [[ -f "$enc_path" ]] || continue

        local out_dir
        out_dir="$(dirname "$out_path")"
        mkdir -p "$out_dir"
        if [[ "$out_dir" == "$REPO_ROOT/.secrets" ]]; then
            chmod 700 "$out_dir"
        fi

        local input_type="dotenv"
        if [[ "$enc_name" == *.keystore.enc ]]; then
            input_type="binary"
        fi
        sops --decrypt --input-type "$input_type" --output-type "$input_type" "$enc_path" > "$out_path"
        chmod 600 "$out_path"
        echo "  decrypted secrets/$enc_name -> ${SECRET_MAP[$enc_name]}"
        count=$((count + 1))
    done

    if [[ $count -eq 0 ]]; then
        echo "No encrypted files found in secrets/ yet."
    fi
}

cmd_push() {
    require_tools
    if [[ ! -f "$REPO_ROOT/.sops.yaml" ]] || grep -q "age1replace_with_your_public_key" "$REPO_ROOT/.sops.yaml"; then
        echo "error: .sops.yaml missing or still has placeholder key. Run: scripts/secrets.sh init" >&2
        exit 1
    fi
    mkdir -p "$SECRETS_DIR"

    local count=0
    for enc_name in "${!SECRET_MAP[@]}"; do
        local src_path="$REPO_ROOT/${SECRET_MAP[$enc_name]}"
        local enc_path="$SECRETS_DIR/$enc_name"
        [[ -f "$src_path" ]] || continue

        local io_type="dotenv"
        if [[ "$enc_name" == *.keystore.enc ]]; then
            io_type="binary"
        fi
        (cd "$REPO_ROOT" && sops --encrypt --filename-override "secrets/$enc_name" --input-type "$io_type" --output-type "$io_type" "$src_path") > "$enc_path"
        echo "  encrypted ${SECRET_MAP[$enc_name]} -> secrets/$enc_name"
        count=$((count + 1))
    done

    if [[ $count -eq 0 ]]; then
        echo "No plaintext secret files found to encrypt."
    fi
}

case "${1:-}" in
    init) cmd_init ;;
    pull) cmd_pull ;;
    push) cmd_push ;;
    *)
        echo "Usage: scripts/secrets.sh <init|pull|push>" >&2
        exit 2
        ;;
esac
