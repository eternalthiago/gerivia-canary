#!/usr/bin/env bash
# Gerivia: traz para o PC o backup mais novo do banco da VM (cópia fora da VM).
# Roda NO PC (não na VM), por exemplo todo dia às 07:00 com o timer do systemd do usuário:
#   ~/.config/systemd/user/gerivia-backup.service  ->  ExecStart=%h/Documentos/Claude/gerivia-backup/copiar-para-pc.sh
#   ~/.config/systemd/user/gerivia-backup.timer    ->  OnCalendar=*-*-* 07:00  Persistent=true
# Guarda os últimos MANTER arquivos (padrão 14) em DESTINO.
set -euo pipefail
VM=${GERIVIA_VM:-opc@132.226.80.180}
CHAVE=${GERIVIA_VM_CHAVE:-$HOME/Downloads/ssh-key-2026-09-05.key}
ORIGEM=${GERIVIA_BACKUP_ORIGEM:-/data/gerivia/backups}
DESTINO=${GERIVIA_BACKUP_DESTINO:-$HOME/Documentos/Claude/gerivia-backups}
MANTER=${GERIVIA_BACKUP_MANTER:-14}
SSH=(ssh -i "$CHAVE" -o BatchMode=yes -o ConnectTimeout=20)
mkdir -p "$DESTINO"
novo=$("${SSH[@]}" "$VM" "ls -1t $ORIGEM/*.sql.gz 2>/dev/null | head -1")
[ -n "$novo" ] || { echo "nenhum backup em $ORIGEM" >&2; exit 1; }
nome=$(basename "$novo")
if [ ! -s "$DESTINO/$nome" ]; then
	nice -n 19 scp -i "$CHAVE" -o BatchMode=yes -q "$VM:$novo" "$DESTINO/$nome.parcial"
	gzip -t "$DESTINO/$nome.parcial"
	mv "$DESTINO/$nome.parcial" "$DESTINO/$nome"
	echo "copiado: $nome ($(du -h "$DESTINO/$nome" | cut -f1))"
else
	echo "já tinha: $nome"
fi
ls -1t "$DESTINO"/*.sql.gz | tail -n +$((MANTER + 1)) | xargs -r rm -f
