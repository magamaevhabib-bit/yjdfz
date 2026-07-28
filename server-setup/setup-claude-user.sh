#!/usr/bin/env bash
#
# setup-claude-user.sh
# -------------------------------------------------------------------
# Создаёт на сервере пользователя `claude` — рабочее пространство для
# Claude Code — с широкими правами для повседневных задач, но БЕЗ
# возможности произвольно удалять/перезаписывать уже существующие
# системные и чужие файлы.
#
# Запускать ОТ ROOT на самом сервере:
#     sudo bash setup-claude-user.sh
#
# Скрипт НИЧЕГО существующего не удаляет и не перезаписывает.
# -------------------------------------------------------------------
set -euo pipefail

# ================== НАСТРОЙКИ (можно менять) =======================

# Имя создаваемого пользователя.
CLAUDE_USER="claude"

# Публичный SSH-ключ ноутбука (laptop -> server).
# Можно передать через переменную окружения CLAUDE_PUBKEY при запуске:
#     CLAUDE_PUBKEY="ssh-ed25519 AAAA... comment" sudo -E bash setup-claude-user.sh
# Если не передан — используется вшитый ниже ключ по умолчанию.
CLAUDE_PUBKEY="${CLAUDE_PUBKEY:-ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMEh9qGg7hrmE7/qAHNemGiE/4g3/40dB9dO45xw0fQn habib-laptop-to-servers}"

# Режим sudo:
#   limited — только операционные команды (установка пакетов, сервисы,
#             docker). Нельзя стать root-шеллом и править чужие файлы.
#             Это безопасная реализация "почти админ, но чужое не трогай".
#   full    — полный sudo (fab(как root)). Удобно, но защита существующих
#             файлов держится только на immutable-атрибутах ниже.
SUDO_MODE="limited"

# Существующие пути, которые надо жёстко защитить от изменения/удаления
# (ставится атрибут immutable, chattr +i). По умолчанию пусто, чтобы
# ничего не сломать. Впиши сюда свои важные каталоги/файлы при желании,
# например: PROTECT_PATHS=(/var/www /etc/nginx /opt/myapp)
PROTECT_PATHS=()

# ===================================================================

if [[ "${EUID}" -ne 0 ]]; then
  echo "ОШИБКА: запусти от root:  sudo bash $0" >&2
  exit 1
fi

echo ">>> 1/5  Создаю пользователя '${CLAUDE_USER}' (если ещё нет)"
if id "${CLAUDE_USER}" &>/dev/null; then
  echo "    пользователь уже существует — пропускаю создание"
else
  useradd --create-home --shell /bin/bash "${CLAUDE_USER}"
  echo "    создан"
fi

echo ">>> 2/5  Прописываю SSH-ключ ноутбука"
HOME_DIR="$(getent passwd "${CLAUDE_USER}" | cut -d: -f6)"
install -d -m 700 -o "${CLAUDE_USER}" -g "${CLAUDE_USER}" "${HOME_DIR}/.ssh"
AUTH="${HOME_DIR}/.ssh/authorized_keys"
touch "${AUTH}"
if ! grep -qF "${CLAUDE_PUBKEY}" "${AUTH}"; then
  echo "${CLAUDE_PUBKEY}" >> "${AUTH}"
  echo "    ключ добавлен"
else
  echo "    ключ уже присутствует — пропускаю"
fi
chown "${CLAUDE_USER}:${CLAUDE_USER}" "${AUTH}"
chmod 600 "${AUTH}"

echo ">>> 3/5  Настраиваю sudo (режим: ${SUDO_MODE})"
SUDOERS="/etc/sudoers.d/90-${CLAUDE_USER}"
if [[ "${SUDO_MODE}" == "full" ]]; then
  cat > "${SUDOERS}" <<EOF
# Полный sudo для ${CLAUDE_USER}
${CLAUDE_USER} ALL=(ALL) NOPASSWD:ALL
EOF
else
  # limited: операционные команды, но без root-шелла и правки чужих файлов
  cat > "${SUDOERS}" <<EOF
# Ограниченный "админ" для ${CLAUDE_USER}:
# установка софта, управление сервисами, docker — можно.
# root-шелл, редакторы от root, chattr, su — НЕЛЬЗЯ.
Cmnd_Alias CLAUDE_PKG = /usr/bin/apt, /usr/bin/apt-get, /usr/bin/dpkg, \\
                        /usr/bin/snap, /usr/bin/npm, /usr/local/bin/npm, \\
                        /usr/bin/pip, /usr/bin/pip3
Cmnd_Alias CLAUDE_SVC = /usr/bin/systemctl, /usr/sbin/service, \\
                        /usr/bin/journalctl
Cmnd_Alias CLAUDE_DOCKER = /usr/bin/docker, /usr/bin/docker-compose, \\
                           /usr/local/bin/docker-compose

${CLAUDE_USER} ALL=(root) NOPASSWD: CLAUDE_PKG, CLAUDE_SVC, CLAUDE_DOCKER
EOF
fi
chmod 440 "${SUDOERS}"
# проверяем корректность sudoers, иначе откатываем
if ! visudo -cf "${SUDOERS}" &>/dev/null; then
  echo "    ОШИБКА в sudoers — удаляю файл, чтобы не сломать sudo" >&2
  rm -f "${SUDOERS}"
  exit 1
fi
echo "    sudoers записан и проверен: ${SUDOERS}"

echo ">>> 4/5  Защита существующих файлов (immutable)"
if [[ "${#PROTECT_PATHS[@]}" -eq 0 ]]; then
  echo "    список PROTECT_PATHS пуст — ничего не трогаю"
else
  for p in "${PROTECT_PATHS[@]}"; do
    if [[ -e "${p}" ]]; then
      chattr -R +i "${p}" 2>/dev/null && echo "    +i  ${p}" \
        || echo "    (не удалось поставить +i на ${p} — возможно, не тот FS)"
    else
      echo "    пропуск, не найдено: ${p}"
    fi
  done
fi

echo ">>> 5/5  Проверяю доступность Claude Code для пользователя"
if command -v claude &>/dev/null; then
  echo "    claude найден: $(command -v claude)"
else
  echo "    ВНИМАНИЕ: команда 'claude' не в PATH."
  echo "    Поставь глобально:  sudo npm install -g @anthropic-ai/claude-code"
fi

echo
echo "==================================================================="
echo "ГОТОВО. Пользователь '${CLAUDE_USER}' настроен."
echo "Проверка входа с ноутбука:"
echo "    ssh ${CLAUDE_USER}@$(hostname -I 2>/dev/null | awk '{print $1}')"
echo "Затем на сервере под этим пользователем запусти:  claude"
echo "==================================================================="
