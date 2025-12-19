#!/bin/bash
# Script: restart_application.sh
# Purpose: Restart an application on macOS
# Usage: restart_application.sh <app_name> <process_name>

# Disable bash job control to prevent "Done" and "Killed" messages
set +m

APP_NAME="$1"
PROCESS_NAME="$2"

# Function to validate input
validate_name() {
    local name="$1"
    local type="$2"
    
    if [[ -z "$name" ]]; then
        echo "Error: $type cannot be empty"
        exit 1
    fi
    
    case "$name" in
        \;|\||\&|\$|\`|\(|\)|\<|\>|\{|\}|\[|\])
            echo "Error: Invalid $type format"
            exit 1
            ;;
    esac
}

# Validate inputs
if [[ -z "$APP_NAME" ]] || [[ -z "$PROCESS_NAME" ]]; then
    echo "Error: Missing required parameters"
    exit 1
fi

validate_name "$APP_NAME" "app name"
validate_name "$PROCESS_NAME" "process name"

# Function to get logged-in user
get_logged_in_user() {
    local os_query_cmd="osqueryi --config_path \"\" --json --logger_min_status 2"
    local query="select distinct(l.user), u.uid FROM logged_in_users l JOIN users u ON lower(l.user) = lower(u.username) where lower(l.type) IN ('active', 'user') ORDER BY time desc"
    
    local user_details
    user_details=$($os_query_cmd "$query" 2>/dev/null)
    
    if [[ -z "$user_details" ]]; then
        echo "Error: No logged-in user found"
        exit 1
    fi
    
    local user_name user_id
    user_name=$(echo "$user_details" | grep -o '"user":"[^"]*' | head -1 | sed 's/"user":"//')
    user_id=$(echo "$user_details" | grep -o '"uid":"[^"]*' | head -1 | sed 's/"uid":"//')
    
    if [[ -z "$user_name" ]] || [[ -z "$user_id" ]]; then
        echo "Error: Could not parse user details"
        exit 1
    fi
    
    echo "${user_name}|${user_id}"
}

# Function to find main application bundle
find_main_app_bundle() {
    local app_name="$1"
    local app_path=""
    
    # Try standard locations first
    if [[ -d "/Applications/${app_name}.app" ]]; then
        app_path="/Applications/${app_name}.app"
    elif [[ -d "/System/Applications/${app_name}.app" ]]; then
        app_path="/System/Applications/${app_name}.app"
    else
        # Use mdfind to search, filter out helpers/extensions
        app_path=$(mdfind "kMDItemKind == 'Application' && kMDItemFSName == '${app_name}.app'" 2>/dev/null | grep -v "Helper" | grep -v "Extension" | head -1)
    fi
    
    if [[ -z "$app_path" ]] || [[ ! -d "$app_path" ]]; then
        echo "Error: Cannot find application '${app_name}'"
        exit 1
    fi
    
    echo "$app_path"
}

# Function to kill process (with job control suppression)
kill_process() {
    local process_name="$1"
    
    echo "Stopping process: $process_name"
    
    # Get PIDs
    local pids
    pids=$(pgrep -fi "$process_name" 2>/dev/null)
    
    if [[ -z "$pids" ]]; then
        echo "Process not running"
        return 0
    fi
    
    # Kill gracefully (SIGTERM)
    for pid in $pids; do
        sudo kill -15 "$pid" 2>/dev/null || true
    done
    
    # Wait up to 10 seconds
    local count=0
    while pgrep -fi "$process_name" > /dev/null 2>&1; do
        sleep 0.5
        count=$((count + 1))
        if [[ $count -gt 20 ]]; then
            # Force kill
            for pid in $(pgrep -fi "$process_name" 2>/dev/null); do
                sudo kill -9 "$pid" 2>/dev/null || true
            done
            sleep 1
            break
        fi
    done
    
    sleep 2
    echo "Process stopped"
}

# Function to start application
start_app_as_user() {
    local app_path="$1"
    local user_name="$2"
    local user_id="$3"
    local process_name="$4"
    
    echo "Starting: $app_path"
    
    # Start app
    if command -v launchctl >/dev/null 2>&1; then
        sudo launchctl asuser "$user_id" sudo -u "$user_name" open -a "$app_path" 2>/dev/null || \
        sudo -u "$user_name" open -a "$app_path" 2>/dev/null
    else
        sudo -u "$user_name" open -a "$app_path" 2>/dev/null
    fi
    
    # Wait for start (max 30 sec)
    local count=0
    while [[ $count -lt 60 ]]; do
        if pgrep -fi "$process_name" > /dev/null 2>&1; then
            local new_pid
            new_pid=$(pgrep -fi "$process_name" 2>/dev/null | head -1)
            echo "Started (PID: $new_pid)"
            return 0
        fi
        sleep 0.5
        count=$((count + 1))
    done
    
    echo "Error: Application did not start"
    exit 1
}

# Main
echo "=== Starting Application Restart ==="

user_info=$(get_logged_in_user)
USER_NAME=$(echo "$user_info" | cut -d'|' -f1)
USER_ID=$(echo "$user_info" | cut -d'|' -f2)

APP_PATH=$(find_main_app_bundle "$APP_NAME")

kill_process "$PROCESS_NAME"
start_app_as_user "$APP_PATH" "$USER_NAME" "$USER_ID" "$PROCESS_NAME"

echo "=== Successfully restarted '$APP_NAME' ==="
