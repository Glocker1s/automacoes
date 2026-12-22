# PostgreSQL Manager | Conferência dos ambientes

Foram conferidos os **25 pares de host e porta** de CorePaqueta, Fundos, Marketdata, Tradechat e Valemobi em `listagem_servidores_postgresql.txt`. O CorePaqueta de referência é o YAML enviado separadamente. O arquivo de PRD informa as origens de backup. Os comandos de Foreign Server e User Mapping estão nas seções de TU, TI, TH e FIX.

## Antes de executar

**Confirme com o DBA os três destinos abaixo.** Os endereços constam na listagem e coincidem com IPs de produção. Os dois ambientes de origem estão habilitados nos respectivos profiles. Desabilitar o host de backup PRD não bloqueia conexões de DBLinks.

| Base e ambiente | Foreign Server | Destino mantido | Motivo da revisão | Linha |
|---|---|---|---|---|
| Valemobi TU | `remote_core` | `10.208.96.105:5432/corePaqueta` | Mesmo IP e porta de Valemobi PRD. O cabeçalho de CorePaqueta PRD indica `10.208.96.103:5433`. | 33 |
| Valemobi TU | `remote_fundos` | `10.208.96.104:5432/Fundos` | Coincide com Fundos PRD, inclusive banco e porta. | 51 |
| Marketdata TI | `remote_trademap` | `10.208.96.105:5432/valemobi` | Coincide com Valemobi PRD. A listagem não traz mapping para esse servidor em TI. | 315 |

**Dois destinos de FIX foram inferidos.** A listagem contém os mappings, mas omite os respectivos comandos `CREATE SERVER`. Os YAMLs usam os cabeçalhos das bases de destino. Confirme a existência dos servidores no dump e os endereços antes de rodar, sobretudo em Valemobi FIX, que está habilitado.

| Base | Foreign Server | Destino proposto | Linhas do mapping e do cabeçalho |
|---|---|---|---|
| Valemobi FIX | `remote_core` | `10.222.80.101:5432/corePaqueta` | 359 e 398 |
| Fundos FIX | `remote_valemobi` | `10.222.80.101:5432/valemobi` | 580, 587 e 344 |

## Hosts habilitados

A tabela mostra o valor de `enabled` em `hosts_env_sync`. Todos os 25 endereços estão preenchidos. Mantive as flags dos hosts do cliente e deixei desabilitados os novos e os que substituíram endereços em branco ou de LAB.

| Base | PRD | TU | TI | TH | FIX |
|---|---|---|---|---|---|
| CorePaqueta | Não | Sim | Sim | Não | Sim |
| Fundos | Não | Sim | Não | Sim | Não |
| Marketdata | Sim | Sim | Sim | Não | Não |
| Tradechat | Não | Sim | Não | Sim | Não |
| Valemobi | Não | Sim | Sim | Não | Sim |

- **Backup e sync com origem PRD** só encontram origem habilitada em Marketdata entre as cinco bases. Para as demais, revise e habilite a entrada de PRD antes dessas ações. Confira também os destinos do survey e as listas padrão.
- **Fundos FIX e Tradechat FIX** continuam com `restore_mode: drop_in_place` herdado do LAB. As entradas estão desabilitadas. Esse modo remove e recria a base no próprio destino. Revise antes de habilitar.
- Usei os nomes DNS completos onde a lista traz apenas o nome. Verifique a resolução no ambiente de execução do AAP. Em Fundos, padronizei `database_name` como `Fundos` conforme TU, TH e os DBLinks. A chave do survey permanece `fundos`. Confirme a capitalização em PRD e os nomes de dumps anteriores.
- A listagem não determina políticas de restore, retenção, mascaramento, preservação de tabelas ou refresh. Mantive essas configurações dos arquivos recebidos.

## Foreign Servers e mappings por ambiente

Cada célula indica **servidores / mappings**. A contagem inclui ambientes desabilitados no planejamento. São 37 definições explícitas de servidor, duas inferidas e 36 mappings únicos. Duas repetições de FIX foram consolidadas nas linhas 352 e 395, e 580 e 587.

| Base | TU | TI | TH | FIX |
|---|---|---|---|---|
| CorePaqueta | 1 / 1 | 5 / 2 | 1 / 1 | 5 / 5 |
| Fundos | 0 / 0 | 1 / 2 | 1 / 1 | 1 / 1 |
| Marketdata | 1 / 1 | 4 / 3 | 3 / 3 | 4 / 4 |
| Tradechat | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| Valemobi | 2 / 2 | 3 / 2 | 4 / 5 | 3 / 3 |

- **CorePaqueta** tem os cinco hosts e portas iguais ao arquivo separado. Corrigi os mappings para respeitar a role `Valemobi` com V maiúsculo. Em `remote_valemobi`, TU usa apenas `postgres`, TI usa `Valemobi` e `postgres`, TH e FIX usam apenas `Valemobi`. Em TH, o login remoto é `husrvalemobi_ro`. Em FIX, `remote_fundos` usa a role local `usr_fundos`. Os servidores `valemobi` e `remote_valemobi` são objetos diferentes.
- **Valemobi TH** tem dois mappings em `remote_core`. A role local `Valemobi` usa `th.valemobi_core` com login `husrvalemobi_ro`. A role `postgres` usa `default.valemobi_core_postgres` com login `Valemobi`.
- **Fundos** tem DBLinks em TI, TH e FIX. Em TI, as roles `Valemobi` e `usr_fundos` têm chaves distintas. Fundos TU e os quatro ambientes de Tradechat não têm DBLinks documentados. A etapa fica fora do escopo nesses casos.
- **Sete servidores em TI** têm definição sem mapping explícito. São `valemobi`, `remote_fundos_ro`, `remote_fundos` e `remote_core` em CorePaqueta, `remote_fundos` e `remote_fundos_ro` em Valemobi, e `remote_trademap` em Marketdata. Foram configurados somente os endereços. O restore exclui `USER MAPPING`. Confirme a necessidade de login antes de usar esses servidores.
- **Outros destinos que merecem revisão** incluem Marketdata TU com `remote_valemobi` no IP de TI, CorePaqueta TI e Valemobi TI com referências a FIX e Marketdata TH e Fundos TH com `10.222.80.30:5433` onde Valemobi TH indica `10.222.80.31:5433`. Marketdata FIX usa `10.208.97.17:55432` em `mkt_slave`. O IP de PRD listado termina em `.18`. Todos foram mantidos conforme o SQL.

## Como aplicar no projeto existente

1. Copie os cinco profiles conferidos de `config/postgres_manager/databases/` e a task `roles/postgres_manager/tasks/43_dblink.yml` juntos. A task seleciona somente os servidores declarados para o ambiente e valida se cada mapping selecionado tem destino. A versão anterior exigia todos os servidores em todos os ambientes.
2. Use `aap/dblink_credentials.yml` como modelo no campo secreto da credencial que injeta `PGM_DBLINK_CREDENTIALS`. Preencha as senhas diretamente no AAP. Mantenha os segredos fora do Git. Há 22 entradas usadas nas cinco bases e uma reservada para DBCVM. Os usuários foram conferidos com a listagem. As senhas foram removidas da fonte, então confirme se as entradas compartilhadas realmente usam a mesma senha.
3. A entrada específica do ambiente substitui o par completo de `default` para a mesma chave. Uma senha vazia na entrada específica causa falha. A seleção de roles em `local_user` é independente. Nos cinco profiles, cada ambiente possui apenas os mappings documentados.
4. Para conferir no AAP, coloque `validar_dblinks.yml` na raiz do projeto e vincule a credencial ao Job Template. Execute em localhost com `banco: corepaqueta` e `ambiente: ti`. O esperado é 2 mappings. Esse validador informa erro de escopo para Tradechat e Fundos TU. No fluxo de restore, a etapa é ignorada nesses casos.
5. Confirme no dump e no destino a existência dos Foreign Servers, das opções `host`, `port`, `dbname`, das roles locais e das permissões. A task 43 usa `ALTER SERVER` e recria os mappings selecionados. Ela não cria servidores ausentes, não apaga servidores extras trazidos do dump e não reaplica `OWNER TO` ou `GRANT USAGE`. Verifique também os servidores herdados que ficaram fora da seleção. O CSV registra proprietários e permissões explícitas para conferência.

## DBCVM e exemplo de LAB

**Mantenha o DBCVM fora da execução no cliente até revisar o inventário.** Migrei o mapping de `postgres` para `default.dbcvm_valemobi`. Preencha usuário e senha. Mantive a conexão `myconn`, os hosts e os endereços originais a pedido. PRD e FIX ainda têm IPs de LAB habilitados. TU não tem host. O servidor `remote_valemobi` só tem endereço em PRD e TI. Faltam TH e FIX. TI e FIX usam `drop_in_place`. Os DBLinks de outras bases para DBCVM seguem os comandos da listagem.

O arquivo `example.yml` é um modelo de LAB com a chave interna `dbcvm_lab`. Seus mappings seguem o novo formato e usam credenciais próprias, fora da credencial do cliente.

## Evidências locais

- Os YAMLs foram relidos com verificação de chaves duplicadas. Conferi host, porta, banco, servidor, role local, chave da credencial e usuário remoto. Os CSVs de `conferencia/` indicam as linhas de `listagem_servidores_postgresql.txt`. Campos de permissão vazios significam ausência de comando explícito no arquivo.
- O Ansible local testou as 20 combinações de base e ambiente de destino, incluindo 15 com DBLink e 5 fora do escopo. Foram testados também os bloqueios por credencial vazia, ausente ou pendente, e os endereços faltantes de DBCVM.
- O planejamento de restore foi conferido com as flags entregues. O planejamento de sync foi simulado em cópias com todos os hosts habilitados. Os testes usaram credenciais fictícias. Nenhum SQL foi executado no cliente. DNS, rede, senhas reais, conteúdo do dump e permissões dependem da validação no ambiente.
