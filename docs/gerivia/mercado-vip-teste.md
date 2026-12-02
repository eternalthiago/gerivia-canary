# Mercado em reais durante o VIP de teste

Durante as 24h do benefício de boas-vindas, a conta só pode consultar o mercado
em reais. Anúncios, compras e lances em BRL são recusados pelas procedures comuns
a site e jogo. Comprar VIP não antecipa o prazo. O mercado em gold continua com
as regras anteriores. Cancelamentos e devoluções continuam disponíveis para não
prender patrimônio. Anúncios de um vendedor ainda em teste também não podem ser
comprados por outra conta.

O prazo fica em gerivia_market_trials por account_id e é gravado antes da concessão
do benefício. Falha de banco impede conceder um teste sem registro e permite nova
tentativa no login seguinte. INSERT IGNORE não renova o prazo ao reconectar.

No startup, marcadores KV recentes de contas novas são migrados. O timestamp do
KV é em milissegundos; entre marcador global e legado usa-se o mais antigo. O filtro
de conta nova acompanha a regra atual de sete dias do benefício de boas-vindas.

Testes: market_db_test.lua (92 verificações em MariaDB real),
market_trial_welcome.lua (8 verificações) e integration_mock.lua (33).
O site tem testes HTTP de consulta, POST direto com moeda adulterada, saldo
inalterado, anúncio recusado mesmo com VIP de 30 dias e fim do prazo.

Publicar o servidor antes do PR correspondente no site, pelo fluxo oficial.
Esta mudança não habilita o mercado em reais se brl_enabled estiver desligado.
