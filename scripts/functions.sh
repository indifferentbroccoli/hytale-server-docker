#!/bin/bash

#================
# Log Definitions
#================
export LINE='\n'                        # Line Break
export RESET='\033[0m'                  # Text Reset
export WhiteText='\033[0;37m'           # White

# Bold
export RedBoldText='\033[1;31m'         # Red
export GreenBoldText='\033[1;32m'       # Green
export YellowBoldText='\033[1;33m'      # Yellow
export CyanBoldText='\033[1;36m'        # Cyan
#================
# End Log Definitions
#================

LogInfo() {
  Log "$1" "$WhiteText"
}
LogWarn() {
  Log "$1" "$YellowBoldText"
}
LogError() {
  Log "$1" "$RedBoldText"
}
LogSuccess() {
  Log "$1" "$GreenBoldText"
}
LogAction() {
  Log "$1" "$CyanBoldText" "====" "===="
}
Log() {
  local message="$1"
  local color="$2"
  local prefix="$3"
  local suffix="$4"
  printf "$color%s$RESET$LINE" "$prefix$message$suffix"
}

download_server() {
  LogAction "Checking server version"
  
  local SERVER_FILES="/home/hytale/server-files"
  local DOWNLOADER_URL="https://downloader.hytale.com/hytale-downloader.zip"
  local DOWNLOADER_ZIP="$SERVER_FILES/hytale-downloader.zip"
  local DOWNLOADER_DIR="$SERVER_FILES/downloader"
  local VERSION_FILE="$SERVER_FILES/.server-version"
  
  mkdir -p "$SERVER_FILES"
  cd "$SERVER_FILES" || exit 1
  
  # Ensure we have the downloader
  if [ ! -d "$DOWNLOADER_DIR" ] || [ -z "$(find "$DOWNLOADER_DIR" -name "hytale-downloader-linux-*" -type f)" ]; then
    LogInfo "Downloading Hytale Downloader..."
    wget -q "$DOWNLOADER_URL" -O "$DOWNLOADER_ZIP" || {
      LogError "Failed to download Hytale Downloader"
      return 1
    }
    
    mkdir -p "$DOWNLOADER_DIR"
    unzip -o -q "$DOWNLOADER_ZIP" -d "$DOWNLOADER_DIR" || {
      LogError "Failed to extract Hytale Downloader"
      return 1
    }
    rm "$DOWNLOADER_ZIP"
  fi
  
  # Find the hytale-downloader executable
  DOWNLOADER_EXEC=$(find "$DOWNLOADER_DIR" -name "hytale-downloader-linux-*" -type f | head -1)
  if [ -z "$DOWNLOADER_EXEC" ]; then
    LogError "Could not find hytale-downloader executable"
    return 1
  fi
  
  chmod +x "$DOWNLOADER_EXEC"
  cd "$(dirname "$DOWNLOADER_EXEC")" || exit 1
  
  # Check if credentials exist (needed for version check)
  local CREDENTIALS_FILE="$DOWNLOADER_DIR/.hytale-downloader-credentials.json"
  local VERSION_ERROR_FILE="/tmp/hytale-version-error"
  local latest_version=""
  local current_version=""
  local PATCHLINE="${PATCHLINE:-release}"
  local DOWNLOADER_BASENAME
  DOWNLOADER_BASENAME="$(basename "$DOWNLOADER_EXEC")"
  
  # Determine how to run the downloader
  DOWNLOADER_CMD="./$DOWNLOADER_BASENAME"
  if ! ./$DOWNLOADER_BASENAME -h &>/dev/null; then
    # Direct execution failed, try QEMU
    if [ -x "/usr/bin/qemu-x86_64-static" ]; then
      LogInfo "Using QEMU emulation for x86_64 binary"
      DOWNLOADER_CMD="/usr/bin/qemu-x86_64-static ./$DOWNLOADER_BASENAME"
    elif [ -x "/usr/bin/qemu-x86_64" ]; then
      LogInfo "Using QEMU emulation for x86_64 binary"
      DOWNLOADER_CMD="/usr/bin/qemu-x86_64 ./$DOWNLOADER_BASENAME"
    else
      LogError "Cannot execute x86_64 binary."
      return 1
    fi
  fi
  
  if [ "$PATCHLINE" != "release" ]; then
    DOWNLOADER_CMD="$DOWNLOADER_CMD -patchline $PATCHLINE"
    LogInfo "Using patchline: $PATCHLINE"
  fi
  
  if [ -f "$VERSION_FILE" ]; then
    current_version=$(cat "$VERSION_FILE")
    LogInfo "Current installed version: $current_version"
  fi

  if [ ! -f "$CREDENTIALS_FILE" ]; then
    # No credentials yet, skip version check
    LogInfo "Hytale login not found - authentication required"
  elif latest_version=$(eval "$DOWNLOADER_CMD -print-version" 2>"$VERSION_ERROR_FILE") && [ -n "$latest_version" ]; then
    LogInfo "Latest available version: $latest_version"

    # Compare versions
    if [ -f "$SERVER_FILES/Server/HytaleServer.jar" ] && [ "$current_version" = "$latest_version" ]; then
      LogSuccess "Server is up to date (version $latest_version)"
      return 0
    fi

    # Download needed
    if [ -f "$SERVER_FILES/Server/HytaleServer.jar" ]; then
      LogInfo "Update available: $current_version -> $latest_version"
    fi
  elif grep -q "invalid_grant" "$VERSION_ERROR_FILE"; then
    LogWarn "Hytale login expired - authentication required"
    rm -f "$CREDENTIALS_FILE"
  else
    LogError "Failed to get latest version: $(cat "$VERSION_ERROR_FILE")"
    return 1
  fi
  
  LogInfo "Downloading server files (this may take a while)..."
  cd "$(dirname "$DOWNLOADER_EXEC")" || exit 1
  eval "$DOWNLOADER_CMD -download-path '$SERVER_FILES/game.zip'" || {
    LogError "Failed to download server files"
    return 1
  }
  
  # Check if authentication was successful
  if [ -f "$DOWNLOADER_DIR/.hytale-downloader-credentials.json" ]; then
    LogSuccess "Hytale Authentication Successful"
  fi
  
  # Extract the files
  LogInfo "Extracting server files..."
  cd "$SERVER_FILES" || exit 1
  unzip -o -q game.zip || {
    LogError "Failed to extract server files"
    return 1
  }
  rm game.zip
  
  # Verify files exist
  if [ ! -f "$SERVER_FILES/Server/HytaleServer.jar" ]; then
    LogError "HytaleServer.jar not found after download"
    return 1
  fi

  # Get version if we don't have it yet (first boot or version check was skipped)
  if [ -z "$latest_version" ]; then
    cd "$(dirname "$DOWNLOADER_EXEC")" || exit 1
    if latest_version=$(eval "$DOWNLOADER_CMD -print-version" 2>/dev/null) && [ -n "$latest_version" ]; then
      LogInfo "Server version: $latest_version"
    fi
  fi

  # Remove outdated AOT cache only if this was an update
  if [ -n "$current_version" ] && [ "$current_version" != "$latest_version" ]; then
    if [ -f "$SERVER_FILES/Server/HytaleServer.aot" ]; then
      LogWarn "Removing outdated AOT cache file (HytaleServer.aot) after update"
      rm -f "$SERVER_FILES/Server/HytaleServer.aot"
    fi
  fi

  # Save version
  if [ -n "$latest_version" ]; then
    echo "$latest_version" > "$VERSION_FILE"
    LogSuccess "Server download completed (version $latest_version)"
  else
    LogSuccess "Server download completed"
  fi
}

keep_login_alive() {
  cd /home/hytale/server-files/downloader || return
  while sleep 7d; do
    if [ -f .hytale-downloader-credentials.json ]; then
      eval "$DOWNLOADER_CMD -print-version" > /dev/null 2>&1
    fi
  done
}

# Attempt to shutdown the server gracefully
# Returns 0 if it is shutdown
# Returns 1 if it is not able to be shutdown
shutdown_server() {
    local return_val=0
    LogAction "Attempting graceful server shutdown"
    
    # Find the process ID
    local pid=$(pgrep -f HytaleServer.jar)
    
    if [ -n "$pid" ]; then
        # Send SIGTERM to allow graceful shutdown
        kill -SIGTERM "$pid"
        
        # Wait up to 30 seconds for process to exit
        local count=0
        while [ $count -lt 30 ] && kill -0 "$pid" 2>/dev/null; do
            sleep 1
            count=$((count + 1))
        done
        
        # Check if process is still running
        if kill -0 "$pid" 2>/dev/null; then
            LogWarn "Server did not shutdown gracefully, forcing shutdown"
            return_val=1
        else
            LogSuccess "Server shutdown gracefully"
        fi
    else
        LogWarn "Server process not found"
        return_val=1
    fi
    
    return "$return_val"
}
