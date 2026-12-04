#!/bin/bash
# PreToolUse: Claude не читает и не меняет файлы с ключами (server/**/.dev.vars, .env*).
# Правило из CLAUDE.md «never commit keys» — здесь оно жёсткое: вызов блокируется до выполнения.
input=$(cat)
fields=$(printf '%s' "$input" | jq -r '[.tool_input.file_path, .tool_input.path, .tool_input.notebook_path, .tool_input.glob, .tool_input.command] | map(select(. != null)) | join("\n")')
if printf '%s' "$fields" | grep -Eq '\.dev\.vars|(^|[/[:space:]"'"'"'=])\.env($|[.[:space:]"'"'"'/])'; then
  jq -n '{hookSpecificOutput:{hookEventName:"PreToolUse", permissionDecision:"deny",
    permissionDecisionReason:"Защита ключей: файлы .dev.vars и .env Claude не читает и не меняет. Ключи меняет сам пользователь или через `wrangler secret put`."},
    systemMessage:"Защита ключей: обращение к файлу с ключами заблокировано"}'
fi
exit 0
