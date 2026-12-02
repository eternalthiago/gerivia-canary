# Hunt inicial: Swamp Trolls

Pântano dos Swamp Trolls, nível mínimo 8, salas dedicadas e criaturas registradas
no datapack (`humanoids/swamp_troll.lua`). Usa a mesma geração segura de salas,
rota e reposição das hunts atuais, com três pontos de spawn para reduzir
a pressão simultânea em personagens recém-chegados. A entrada foi acrescentada ao fim do catálogo
para preservar as coordenadas físicas das cinco fileiras iniciais existentes.

Validação: private_hunt_rooms_mock.lua, incluindo 24 salas iniciais, 6840 pisos,
rotas válidas, colisões e expansão acima de 250 salas. Este PR não altera o idle
offline nem as regras VIP existentes.
