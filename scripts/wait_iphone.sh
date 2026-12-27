#!/bin/bash
# Ждёт, пока iPhone разблокируют: wait_iphone.sh [секунд, по умолчанию 120; 0 — проверить один раз]. Код 1 — не дождались.
device=00008101-000208E23CD0001E
end=$((SECONDS + ${1:-120}))
while :; do
  if xcrun devicectl device info lockState --device "$device" --timeout 15 2>&1 | grep -q "passcodeRequired: false"; then
    echo "iPhone доступен"; exit 0
  fi
  [ $SECONDS -ge $end ] && break
  sleep 3
done
echo "iPhone заблокирован или не найден"
exit 1
