#!/usr/bin/env bash
# Instala o gerivia-deploy na VM. Rode na VM, como o usuário que já usa o docker (opc), de dentro de uma
# cópia desta pasta:   bash instalar.sh
# Pode rodar de novo para atualizar o programa: config.json e chaves existentes não são tocados.
set -euo pipefail
cd "$(dirname "$0")"
DIR=${GERIVIA_DEPLOY_DIR:-/data/gerivia/deploy}
S=""; [ "$(id -u)" = 0 ] || S="sudo -n"

mkdir -p "$DIR"/{keys,repos,stage}
chmod 700 "$DIR/keys"
install -m 755 gerivia_deploy.py "$DIR/gerivia-deploy"
[ -f "$DIR/config.json" ] || { install -m 600 config.example.json "$DIR/config.json"; echo "criado $DIR/config.json (confira os caminhos)"; }

# Chave só-leitura (deploy key) para cada repositório privado.
for r in gerivia-server gerivia-site gerivia-webclient; do
    k="$DIR/keys/$r"
    [ -f "$k" ] || ssh-keygen -q -t ed25519 -N "" -C "gerivia-deploy@$(hostname -s) $r" -f "$k"
done
ssh-keygen -F github.com >/dev/null 2>&1 || ssh-keyscan -t ed25519 github.com >> ~/.ssh/known_hosts 2>/dev/null

# Timer: a cada minuto roda a fila do painel (e verifica o GitHub a cada check_interval).
U=$(id -un)
$S tee /etc/systemd/system/gerivia-deploy.service >/dev/null <<EOF
[Unit]
Description=Gerivia: fila de publicações do painel
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
User=$U
Environment=GERIVIA_DEPLOY_CONFIG=$DIR/config.json
ExecStart=/usr/bin/python3 $DIR/gerivia-deploy fila
TimeoutStartSec=3h
Nice=5
EOF
$S tee /etc/systemd/system/gerivia-deploy.timer >/dev/null <<EOF
[Unit]
Description=Gerivia: fila de publicações do painel (a cada minuto)

[Timer]
OnBootSec=2min
OnUnitInactiveSec=60s
AccuracySec=5s

[Install]
WantedBy=timers.target
EOF
command -v restorecon >/dev/null && $S restorecon /etc/systemd/system/gerivia-deploy.* || true
$S systemctl daemon-reload
$S systemctl enable --now gerivia-deploy.timer
$S ln -sf "$DIR/gerivia-deploy" /usr/local/bin/gerivia-deploy

echo
echo "Instalado. Falta dar acesso de leitura aos repositórios (uma vez). No PC, com o gh logado:"
for r in gerivia-server gerivia-site gerivia-webclient; do
    echo "  gh repo deploy-key add - -R eternalthiago/$r -t 'VM gerivia-deploy' <<< '$(cat "$DIR/keys/$r.pub")'"
done
echo
echo "Depois, na VM:"
echo "  gerivia-deploy status                      # confere acesso e mostra o que está no ar"
echo "  gerivia-deploy marcar server <commit>      # se o status disser 'sem_base' (idem site e client)"

# Limpeza diária (07/12): versões antigas, imagens sem uso, cache de build e backups velhos.
$S tee /etc/systemd/system/gerivia-limpeza.service >/dev/null <<FIMUNIT
[Unit]
Description=Gerivia: limpa versões antigas, imagens sem uso e cache de build
After=docker.service

[Service]
Type=oneshot
User=$U
ExecStart=/usr/bin/python3 $DIR/gerivia-deploy limpar
Nice=10
FIMUNIT
$S tee /etc/systemd/system/gerivia-limpeza.timer >/dev/null <<FIMUNIT
[Unit]
Description=Gerivia: limpeza diária

[Timer]
OnCalendar=*-*-* 07:30:00 UTC
Persistent=true

[Install]
WantedBy=timers.target
FIMUNIT
$S systemctl daemon-reload
$S systemctl enable --now gerivia-limpeza.timer
