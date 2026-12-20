#!/usr/bin/env bash
# Puts Vela's user-local toolchain on PATH for the current shell session.
# Usage: source ./scripts/linux/tools.sh

_vela_tools_root="${VELA_TOOLS_ROOT:-$HOME/.local/vela-tools}"

if [ -z "${JAVA_HOME:-}" ] && [ -x "$_vela_tools_root/java/bin/javac" ]; then
  export JAVA_HOME="$_vela_tools_root/java"
elif [ -z "${JAVA_HOME:-}" ] && command -v javac >/dev/null 2>&1; then
  _vela_javac="$(readlink -f "$(command -v javac)")"
  export JAVA_HOME="$(dirname "$(dirname "$_vela_javac")")"
  unset _vela_javac
fi

if [ -z "${ANDROID_HOME:-}" ] && [ -d "$_vela_tools_root/android" ]; then
  export ANDROID_HOME="$_vela_tools_root/android"
elif [ -z "${ANDROID_HOME:-}" ] && [ -d "$HOME/Android/Sdk" ]; then
  export ANDROID_HOME="$HOME/Android/Sdk"
fi
if [ -n "${ANDROID_HOME:-}" ]; then
  export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
fi

# Ensure NVM Node 22+ is available in non-interactive shells if node isn't on PATH.
if ! command -v node >/dev/null 2>&1 && [ -d "$HOME/.nvm/versions/node" ]; then
  _vela_node_bin="$(ls -1d "$HOME/.nvm/versions/node"/v22.*/bin 2>/dev/null | sort -V | tail -n1 || true)"
  if [ -n "$_vela_node_bin" ] && [ -d "$_vela_node_bin" ]; then
    export PATH="$_vela_node_bin:$PATH"
  fi
  unset _vela_node_bin
fi

_vela_prepend_path() {
  if [ ! -d "$1" ]; then
    return 0
  fi
  case ":$PATH:" in
    *":$1:"*) ;;
    *) export PATH="$1:$PATH" ;;
  esac
}

if [ -n "${ANDROID_HOME:-}" ]; then
  _vela_prepend_path "$ANDROID_HOME/cmdline-tools/latest/bin"
  _vela_prepend_path "$ANDROID_HOME/platform-tools"
fi
if [ -n "${JAVA_HOME:-}" ]; then
  _vela_prepend_path "$JAVA_HOME/bin"
fi
_vela_prepend_path "$_vela_tools_root/bin"
_vela_prepend_path "$_vela_tools_root/flutter/bin"

export FLUTTER_SUPPRESS_ANALYTICS="${FLUTTER_SUPPRESS_ANALYTICS:-true}"

unset -f _vela_prepend_path
unset _vela_tools_root
