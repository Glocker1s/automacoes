# SQL Server Manager — V2 (refatoração — candidata à homologação)

Automação Ansible/AAP para backup FULL, restore e sync de SQL Server Windows. Mantém o padrão funcional do PostgreSQL Manager e utiliza a integração Windows/SMB/Invoke-Sqlcmd do SQL Patch Manager. Não é uma substituição para a política corporativa de recuperação de desastre. Não executar em PRD/HML antes de homologar.

## 1. Escopo

- `backup`: um backup FULL por execução, valida e publica no CIFS. Retenção do arquivo publicado na ação backup; cleanup opcional após sync/restore.
- `restore`: consome um FULL já publicado (`latest` ou nome exato); aceita FULL externo único sem manifesto com aviso.
- `sync`: gera um FULL e distribui o mesmo backup aos destinos, vinculando nome, GUID e tamanho; falha na origem impede qualquer restore.
- FULL convencional ou `COPY_ONLY`; compressão e checksum configuráveis. COPY_ONLY não altera a base diferencial, mas continua sendo FULL restaurável de forma independente. Desabilitar só com aprovação DBA.
- Armazenamento independente local/CIFS direto para backup e restore. Não transfere `.bak` pelo execution node.
- `promote`: restore em `_restoring`; valida e elimina `_old` anterior; original vira `_old` OFFLINE; auxiliar assume o nome original. Não usa WITH REPLACE.
- `restore_only`: cria `_new`, aplica a mesma segurança e validações; original e `_old` não são modificadas. `_new` fica ONLINE/MULTI_USER depois de validada.
- Segurança da base original é obrigatória. Reconstrução controlada na auxiliar; comparação final de usuários, roles, memberships, permissões, SIDs e ownership. Não altera logins, senhas nem roles da instância.
- Execução em Windows via WinRM, autenticação integrada, `Invoke-Sqlcmd`, compartilhamento via PSDrive, `set_stats` para integração com workflow de e-mail.

Não implementado: gerenciamento de AG/Always On, failover, replicação, mirroring, backups diferenciais/log, restore in-place, restore de base inexistente sem baseline de segurança, backup multi-set/striped, FILESTREAM, preserve_data, backup/restore da instância/master/msdb, SQL Agent e migração de logins. Não implementa política de mascaramento genérica; há um hook opcional para SQL de pós-restore revisado por DBA. Não há descoberta automática nem modificação de topologia. SQL Server 2017+ é a baseline de implementação; primeira homologação planejada SQL Server 2022. Outros casos devem ser testados.

## 2. Fluxo

```mermaid
flowchart TD
  A[Controller: survey, profile e plano] --> B{Ação}
  B -->|backup / sync| C[Backup FULL, HEADERONLY e VERIFYONLY]
  C --> D[Publicar backup e marcador CIFS]
  D --> E{Backup com sucesso?}
  E -->|não| R[Relatório e falha]
  E -->|backup concluído| R
  E -->|sync| F[Precheck e captura de segurança original]
  B -->|restore| F
  F --> G[Selecionar .bak, FILELISTONLY, VERIFYONLY com MOVE]
  G --> H[Excluir auxiliar anterior e restaurar RESTRICTED_USER]
  H --> I[Reconstruir segurança a partir do destino]
  I --> J[Pós-restore opcional, DBCC e comparação]
  J --> K{Modo}
  K -->|promote| L[Excluir _old, trocar nomes, manter _old OFFLINE]
  K -->|restore_only| M[Liberar _new]
  L --> O[Cleanup CIFS opcional após sucesso global]
  M --> O
  O --> R[Relatório e anexos CIFS]
  J -->|falha| N[Não promover; isolar auxiliar e preservar original]
  N --> R
```

## 3. Pré-requisitos / AAP

| Componente | Requisito |
|---|---|
| Execution Environment | ansible-core compatível com `ansible.windows >= 2.7` (recomenda-se validar com o EE do cliente), pywinrm com NTLM, coleção instalada por `requirements.yml` |
| Windows | WinRM funcional; padrão 5985 HTTP + NTLM + message encryption always. HTTPS configurável. Windows PowerShell 5.1 ou superior compatível com módulo. |
| SQL Server | instância Windows local ao host Ansible, SQL Server 2017+; módulo PowerShell `SqlServer` instalado, recomendado v22+ e TLS corretamente configurado. |
| Conta Machine AAP | `ansible_user` / `ansible_password`; conta Windows com login SQL sysadmin na V2, acesso local aos diretórios temporários, WinRM e permissão de escrita em %ProgramData%\SQLServer_Manager\locks (ACL restrita à conta AAP/administradores). Avaliar privilégio mínimo em evolução posterior. |
| Conta CIFS (mesma credencial Machine) | acesso ao share para ler/escrever catálogo, ler backups e marcadores, criar/abrir sidecar .lock durante restore, excluir .bak e marcador se cleanup habilitado e publicar anexos no share de e-mail. |
| Conta de serviço SQL | acesso aos diretórios locais de dados/logs/staging. No modo `cifs` também precisa acesso direto ao UNC (não herda credenciais PowerShell). |
| Capacidade | espaço para `.bak` local se aplicável, base original + `_old` + auxiliar até o promote, espaço temporário de CHECKDB, storage/rede. |
| AAP | Job Template aponta para `sqlserver_manager.yml`, inventory com localhost ou localhost implícito, credenciais, timeout superior às operações; sem limit que exclua grupos dinâmicos; forks suficientes. Não usar check mode. |

Utilize a credencial Machine do AAP (`ansible_user` e `ansible_password`) tanto para WinRM quanto para autenticação SMB (catálogo, transferências, cleanup e anexos). Não é necessária credencial CIFS customizada. Para SMB, um usuário sem domínio explícito recebe o prefixo `ssm_cifs_domain`; nomes `DOMÍNIO\usuario` e `usuario@dominio` são preservados. No WinRM permanece o nome original da credencial. O `win_powershell` usa `sensitive_parameters` e `no_log`, sem arquivo de senha no disco. Nunca registrar senhas no Git ou survey. O resumo exibe nomes de objetos e mensagens SQL, que podem conter informações sensíveis; restringir acesso a job/report e não introduzir segredos nos scripts.

### Configuração central de CIFS

No `roles/sqlserver_manager/defaults/main.yml`:

```yaml
ssm_cifs_enabled: true
ssm_cifs_label: "producao"
ssm_cifs_path: "/Ansible/sqlserver_manager"
ssm_cifs_backup_path: "{{ ssm_cifs_path }}"
ssm_cifs_attachment_path: "/Ansible/mail_attachments"
ssm_cifs_addresses:
  tutihofix: "//192.168.0.247/certs"
  producao: "//192.168.0.149/certs"
ssm_cifs_workgroup: "agorasenior.corp"
ssm_cifs_domain: "{{ ssm_cifs_workgroup }}"
```

Os endereços e domínio seguem o padrão fornecido do Oracle/PostgreSQL; para LAB, substituir mapa, label e domínio antes de executar. O label identifica o compartilhamento, não o ambiente SQL de origem/destino. A mesma seleção serve a todos os destinos de uma execução. O controller converte o endereço `//servidor/share` em UNC `\\servidor\share` e o caminho em subdiretório Windows. O profile não define mais `cifs.share_root` e `cifs.subpath`; remova essas chaves ao migrar da V1.1 (o controller rejeita a configuração antiga). `ssm_cifs_enabled: false` bloqueia backup/restore/sync, pois o catálogo compartilhado continua obrigatório mesmo no modo local. O SMB é acessado pelo PowerShell/Windows e não utiliza `smbclient`, mount Linux, arquivo de senha ou parâmetro de versão CIFS. No modo direto, a conta de serviço do SQL Server também deve ter acesso ao UNC; a credencial Machine não substitui essa permissão.

Validação manual de conexão (no Windows, mesma identidade da automação):

```powershell
Import-Module SqlServer
Invoke-Sqlcmd -ServerInstance '.' -Database master -Query 'SELECT @@SERVERNAME, @@VERSION, IS_SRVROLEMEMBER(''sysadmin'') AS IsAdmin' -ErrorAction Stop
```

O profile permite `trust_server_certificate: true` por host para LAB sem cadeia confiável; padrão false. Não habilitar indiscriminadamente no cliente.

## 4. Survey

| Variável | Tipo / default | Uso |
|---|---|---|
| `ssm_action` | escolha `backup`, `restore`, `sync` | Ação |
| `ssm_database_key` | texto/choice obrigatório | Nome do profile, por exemplo `database_lab` |
| `ssm_source_env` | texto, vazio | Usa default do profile |
| `ssm_source_host` | texto, vazio | Nome/IP; obrigatório se origem ambígua |
| `ssm_target_envs` | multi-select, vazio | Lista ou CSV; sync usa defaults se ambos filtros vazios |
| `ssm_target_hosts` | texto/multi-select, vazio | Nome/IP; intersecta filtro de ambientes quando ambos preenchidos |
| `ssm_restore_backup_name` | texto, `latest` | Somente restore; sync ignora seleção e usa backup da execução |
| `ssm_confirm_restore` | escolha `nao`, `sim` | `sim` obrigatório para restore/sync |
| `ssm_restore_mode` | escolha `''`, `promote`, `restore_only` | Vazio usa config por host/profile |

Ambientes `prd`, `prod`, `production` são protegidos como destinos por default, inclusive quando a seleção explícita os inclui. Configurar demais nomes de produção em `ssm_protected_envs`. Validar com DBA que cada alias aponta realmente para o ambiente correto. Uma origem única é exigida também no restore puro, para identificar o catálogo. `latest` significa último manifesto publicado dessa origem (não último arquivo `.bak` encontrado).

Exemplo de extra vars para sync:

```yaml
ssm_action: sync
ssm_database_key: database_lab
ssm_source_env: prd
ssm_target_envs: [ti, tu]
ssm_confirm_restore: sim
```

## 5. Profiles / configurações

Arquivo `config/sqlserver_manager/databases/database_lab.yml` contém **exemplos fictícios** e isolamento desabilitado; não é inventário pronto do LAB. A configuração real será feita quando o LAB for recuperado. Estrutura `cm.sqlserver_manager.databases.<key>` igual ao padrão do PGM. `hosts_env_sync` é um mapa ambiente -> lista de hosts. Cada host pode definir `database_name`, `instance_name`, `connection_target`, `source`, `target`, `enabled`, `backup`, `restore`, WinRM e confiança TLS. Default da conexão SQL: `.` ou `.\INSTANCIA`, executado no host Windows indicado. Não usar listener/endpoint remoto na V2. A automação compara host físico e instância informados pelo SQL Server.

Precedência das opções operacionais: defaults da role < bloco `backup` / `restore` do profile < bloco do host. `ssm_restore_mode` não vazio é override explícito final. Credenciais e timeouts permanecem defaults/extra vars. Para alternar COPY_ONLY e storage, editar os blocos correspondentes (um host pode sobrescrever o profile).

```yaml
backup:
  copy_only: false      # false = FULL convencional
  compression: true
  checksum: true
  storage_mode: cifs    # local | cifs
restore:
  storage_mode: local   # local | cifs, independente do backup
  mode: promote         # promote | restore_only
  data_dir: 'D:\SQLData' # vazio usa InstanceDefaultDataPath
  log_dir: 'E:\SQLLogs'  # vazio usa InstanceDefaultLogPath
  dbcc_checkdb: true
  staging_isolation_confirmed: false
  post_restore_sql_files: []
```

| Backup | Restore | Transferência |
|---|---|---|
| local | local | SQL -> disco origem -> SMB -> disco destino -> SQL |
| local | cifs | SQL -> disco origem -> SMB -> SQL destino |
| cifs | local | SQL -> SMB -> disco destino -> SQL |
| cifs | cifs | SQL origem -> SMB -> SQL destino |

O modo direto ainda usa credencial SMB para catálogo/manifesto, não para o comando nativo SQL. Sem acesso da conta de serviço ao UNC, a operação falha; não existe fallback silencioso. Um teste PSDrive não prova acesso da conta de serviço SQL. O acesso nativo é confirmado pelo próprio BACKUP/HEADERONLY/VERIFYONLY. Diretórios de dados/logs devem ser previamente preparados com ACL e capacidade; `Ensure-LocalDir` tenta criar se não existirem, mas não altera ACL.

Catálogo: `<share_root>\<subpath>\<database_key>\<source_env>\<source_name>\<backup>.bak` e `<backup>.bak.ready.json`. Backup local publica `.partial` antes de renomear. Direto grava nome único e só publica marcador depois da validação. `sync` valida GUID e tamanho do manifesto. Externo sem marcador somente com nome exato: DBA é responsável por origem, autorização e por garantir que cópia foi finalizada; HEADERONLY verifica nome da base e tipo FULL, não a cadeia de custódia. Backup publicado é mantido por padrão; cleanup opcional descrito abaixo. Artefatos parciais/sem marcador e cópias locais de operações com erro devem ser revisados/limpos manualmente. Não usar compartilhamento com escritores não confiáveis. Backup e manifestos devem ter ACL/criptografia/retention compatíveis com os dados sensíveis. Sem criptografia adicional de backup na V2.

## 6. Segurança — como funciona

1. Captura `capture_security.sql` na original de destino, via JSON: owner do banco, usuários vinculados a logins, SIDs, tipo, default schema, roles customizadas/owners, memberships (inclusive roles fixas), schemas/owners, objetos com owner explícito, permissões por database/schema/objeto/coluna, incluindo `public`/`guest` quando explícitas.
2. Valida cobertura antes de restaurar. Destino sem login para usuário original bloqueia. Não cria logins. SIDs de PRD não são reaproveitados.
3. Restore auxiliar `RESTRICTED_USER` com nomes físicos exclusivos e MOVE dinâmico por arquivo. Captura segurança herdada. Se identificar recurso não suportado, bloqueia e tenta colocar auxiliar OFFLINE.
4. Remove memberships herdados, transfere ownership necessário, remove usuários/roles customizados de PRD na auxiliar. Recria roles e usuários com `CREATE USER ... FOR LOGIN` do destino; SID passa a ser do login correto (mesma finalidade de `ALTER USER ... WITH LOGIN`, sem manter permissões antigas). Ajusta owner do banco, roles, schemas, objetos e memberships. Nunca toca em logins da instância.
5. Reconstitui grants explícitos conforme destino, inclusive DENY, GRANT WITH GRANT OPTION e exceção REVOKE de coluna. Quando necessário, limpa grants residuais e reconstrói (owner changes podem remover grants; por isso vêm antes). Identificadores escapados com brackets, literais com aspas duplicadas. `minor_id` é normalizado: compara nomes de colunas, não IDs físicos.
6. Compara os registros normalizados: mesmos usuários, mapeamentos, SIDs, roles, memberships, grants e ownership. Schemas novos de PRD só são admitidos com owner dbo; schema original ausente bloqueia. Objetos/colunas com grants ou owner de HML que não existem no backup bloqueiam. Antes do corte, recaptura segurança da base original e bloqueia drift. Pós-restore opcional roda antes da validação final. CHECKDB PHYSICAL_ONLY (não CHECKDB integral) por padrão. Após liberação, nova comparação.

**Cobertura V2 deliberadamente limitada:** usuários SQL autenticados por instância e usuários/grupos Windows com login explícito, roles custom/fixas, estados G/D/W/R com grantor dbo, classes de permissão 0/1/3, owners de database/schema/objeto/role. Casos com grantor não-dbo, login ausente no destino, contained users, users without login, application roles, certificados/chaves, módulos com EXECUTE AS, módulos criptografados/assinados, database DDL triggers, RLS, DDM, CLR, credenciais/external sources, chaves Always Encrypted, auditoria, classes adicionais e ownership de alguns securables são bloqueados ou causam falha segura; detecção não pretende cobrir todos os recursos SQL Server. TDE/backup criptografado exige chave/certificado no destino e homologação; sem provisionamento de chaves. Não certifica equivalência de acesso efetivo de toda a instância (sysadmin, server roles, grupos AD, módulos, cross-db, server-level securables, novos objetos cobertos por grants abrangentes). Não preserva IDs de principais, propriedades gerais de banco (ex.: Service Broker, compatibility level) nem configurações específicas de aplicação; validar com cliente. Snapshot de segurança é transmitido entre tasks via contexto Ansible (JSON em base64, não criptografado), com no_log. Não é exportado aos anexos; proteger acesso ao AAP, cache de facts e EE; desabilitar cache persistente para esses dados. Original/_old preservam configuração anterior.

### Isolamento e proteção de dados — obrigatório

`RESTRICTED_USER` NÃO é isolamento absoluto: `db_owner`, `dbcreator` e `sysadmin` podem acessar a auxiliar. Antes de habilitar `restore.staging_isolation_confirmed: true`, garantir controles operacionais do DBA: acesso à instância/auxiliar somente por identidades autorizadas durante preparação, impedir jobs e aplicações de conectar à auxiliar ou `_old`, bloquear reconexões durante cutover, impedir alterações de segurança concorrentes, autorizar uso de dados PRD em HML e implementar masking/controle quando requerido. O booleano é um atestado operacional, não implementa esses controles. Se não for possível isolar a auxiliar, não executar. Restore com segurança herdada temporariamente pode expor dados. Pós-restore é código confiável sysadmin, não sandbox.

## 7. Promote / recuperação

Depois de todos os checks, confirma identidades por `database_id`. `_old` anterior é excluída automaticamente, se existir, após verificação de que é base standalone e no estado suportado. Se offline, torna online para que DROP elimine arquivos; manter isolamento mesmo nessa janela. Exclusão é irreversível para a `_old` anterior. Antes da troca, desliga async statistics, aplica SINGLE_USER WITH ROLLBACK IMMEDIATE, renomeia original e auxiliar, coloca nova `_old` OFFLINE, libera nova original MULTI_USER. Renomear não altera arquivos físicos; cada restore tem nomes exclusivos. A janela de corte é pequena, mas restore/DBCC podem impactar recursos mesmo antes dela.

A troca não é transação atômica. Em erro antes de liberar nova ativa, tenta recuperar original pelo database_id; auxiliar com erro fica OFFLINE quando possível, ou RESTORING. Se nova ativa já MULTI_USER, não desfaz automaticamente possíveis escritas. Se houver queda de WinRM/AAP ou crash, a recuperação automática pode não executar; DBA deve verificar `sys.databases` e `sys.master_files` antes de reexecutar. O lock persistente por instância/base é um arquivo criado atomicamente em %ProgramData%\SQLServer_Manager\locks. Cada etapa verifica a propriedade; não depende da sessão WinRM. Em perda de transporte ou recuperação incerta, é mantido para intervenção DBA. Não bloqueia alterações manuais/SQL Agent nem é lock distribuído. Não executar operações manuais concorrentes. A automação remove automaticamente a auxiliar preexistente correspondente ao modo escolhido (`_restoring` em promote, `_new` em restore_only), após validar a original, sua segurança, HEADERONLY e VERIFYONLY WITH MOVE, antes do RESTORE. Não usa WITH REPLACE. Valida database_id, nome reservado e topologia standalone; aceita ONLINE, OFFLINE e RESTORING; outros estados bloqueiam. A exclusão é irreversível; `VERIFYONLY` pode exigir espaço livre antes da remoção da auxiliar antiga. A ação restore_only nunca remove `_old` ou `_restoring`; promote não remove `_new`.

Consulta de diagnóstico (master):

```sql
SELECT database_id,name,state_desc,user_access_desc,is_read_only FROM sys.databases ORDER BY name;
SELECT DB_NAME(database_id) AS database_name, name, physical_name FROM sys.master_files ORDER BY database_id,file_id;
```

Não executar renomeações automáticas de rollback após a nova base ter recebido escritas; decidir com DBA.

## 8. Desempenho, timeouts e report

- Backup único por sync. `ssm_parallel_restores` (default 1) controla batches de destinos; ajustar depois de medir capacidade. Diferentes destinos usam o mesmo .bak; se houver falha em um, outros destinos independentes podem continuar. Não é transação distribuída.
- Timeouts de SQL (`query`, `backup`, `restore`, `promote`) em segundos; default consultas 300, backup/restore 14400, promote 300. `ssm_transfer_timeout_seconds` é limiar de aviso: Copy-Item é síncrono e não cancela por esse valor. AAP/WinRM podem encerrar sessão se limite externo for menor; dimensionar. Não há streaming em tempo real de STATS; `win_powershell` devolve resumo após execução.
- `RESTORE VERIFYONLY WITH MOVE` verifica disponibilidade de arquivo/metadata/espaço na perspectiva do SQL, não reserva espaço. SQL/SMB falham se faltar espaço. Cópias usam tamanho; não há hash criptográfico dos arquivos. CHECKSUM/VERIFYONLY no destino verificam integridade conforme disponível. Backup local verifica antes de publicar; sync/restore verifica novamente antes de consumir. CHECKDB PHYSICAL_ONLY reduz custo e não substitui validação lógica completa.
- HTML consolidado + logs por host/etapa em TXT (`.log`) no AAP e CIFS, incluindo etapas, mensagens informativas do BACKUP/RESTORE retornadas pelo Invoke-Sqlcmd, erros, avisos e metadata de backup. Log do controller inclui planejamento e cleanup. `set_stats` produz `send_mail_subject`, `send_mail_body`, campos CIFS, `send_mail_attachments`, `send_mail_cifs_remote_files`, `cifs_workgroup` e `ssm_report_rows`. O envio depende do workflow de e-mail existente, configurado para sucesso e falha. Não há SMTP direto. Job falha ao final se qualquer operação falhar; falhas de cleanup/publicação são SUCESSO COM AVISO se operações foram bem-sucedidas. Não é transcript completo do SQL Server nem captura streaming em tempo real.

### Cleanup opcional do backup no CIFS

No defaults, defina `ssm_cleanup_cifs_backup_after_restore: true` para habilitar globalmente. Opcionalmente, sobrescreva por profile:

```yaml
cifs:
  cleanup_backup_after_restore: true
```

O padrão permanece `false`; a chave opcional do profile tem prioridade. O cleanup é executado pelo controller depois de todos os destinos, **somente** nas ações `restore` e `sync` com sucesso integral e uma referência única de backup (nome, GUID e tamanho) com manifesto gerenciado. Remove exclusivamente o `.bak` consumido e seu `.ready.json`; `latest` passa a resolver o próximo backup publicado. A ação `backup` isolada sempre mantém o arquivo. Backups externos sem manifesto não são excluídos automaticamente. Em falha, mantém o backup quando a exclusão ainda não começou, registra aviso; uma falha parcial ao excluir o marcador pode exigir limpeza manual. Cópias locais seguem `cleanup_local` independentemente da retenção CIFS.

Um sidecar `.bak.lock` é usado como guard exclusivo breve para criar/remover reservas `.bak.lease.<token>` e executar cleanup. Cada destino mantém sua própria reserva até a finalização, inclusive entre sessões WinRM. Cleanup bloqueia se qualquer reserva existir. Em falha de transporte uma reserva pode permanecer: verificar o estado antes de removê-la manualmente. Validar FileShare.None, UNC autenticado e ACLs no CIFS real. O lock não cobre o intervalo entre destinos de jobs distintos, nem consumidores externos. Não iniciar jobs simultâneos sobre o mesmo catálogo quando o cleanup estiver habilitado; configurar a concorrência e coordenação operacional no AAP. Não remover sidecars enquanto houver consumidores. Não é política de retenção global nem limpeza de arquivos históricos por idade.

### Anexos de log no workflow de e-mail

```yaml
ssm_report_cifs_enabled: true
ssm_cifs_delegate_host: ''
ssm_cifs_attachment_path: /Ansible/mail_attachments
send_mail_cifs: "{{ ssm_cifs_label }}"
send_mail_cifs_path: "{{ ssm_cifs_attachment_path }}"
send_mail_cifs_address: "{{ ssm_cifs_addresses }}"
cifs_workgroup: "{{ ssm_cifs_workgroup }}"
```

Por padrão, usa o label e mapa CIFS central, pasta de e-mail separada e um host Windows que respondeu à operação. Os campos genéricos `send_mail_*` mantêm a compatibilidade com o workflow e podem ser sobrescritos se necessário. O host publicador opcional deve existir no inventory com conexão WinRM e credenciais válidas; pode ser usado inclusive quando o planejamento falha. A mesma credencial SMB da automação deve permitir publicação. Sem host disponível/CIFS, o HTML continua e informa falha de anexos. São gerados arquivos únicos por execução e host, incluindo falhas e destinos não executados, mais um log controller. Os nomes efetivamente publicados são passados ao workflow, não caminhos do EE. Cleanup do `.bak` não exclui anexos; a retenção dos anexos segue a rotina do workflow/cliente. Os logs podem conter nomes e mensagens SQL sensíveis; proteger o share e o e-mail. Não registrar credenciais nem scripts de segurança.

## 9. Organização dos arquivos

| Arquivo | Responsabilidade |
|---|---|
| `sqlserver_manager.yml` | Cinco plays: controller, backup, barreira, restore, report |
| `00_normalize_inputs.yml` | Survey e confirmação |
| `10_load_database_config.yml` | Profile e expansão de hosts |
| `20_resolve_plan.yml` | Origem, destinos, proteção de ambientes |
| `25_create_dynamic_hosts.yml` | WinRM dinâmico |
| `30_effective_config.yml` | Configuração por host e validação |
| `backup.yml` | Precheck, preparação, BACKUP DATABASE, HEADERONLY/VERIFYONLY, publicação e cleanup local |
| `restore.yml` | Orquestração do restore, com tarefas nomeadas e block/rescue/always |
| `31_initialize_operation.yml` | Inicialização e lock persistente da base |
| `32_publish_backup.yml` | Publicação do .bak e manifesto |
| `33_capture_security.yml` | Snapshot original do destino |
| `34_resolve_restore_backup.yml` | Seleção, reserva SMB, cópia e HEADERONLY |
| `35_prepare_restore.yml` | FILELISTONLY, MOVE e VERIFYONLY |
| `36_apply_security.yml` | Reconstrução e comparação de usuários, roles e permissões |
| `37_validate_security.yml` | Validação dos snapshots antes da liberação |
| `42_post_restore.yml` | SQL opcional de pós-restore |
| `46_promote_database.yml` | Cutover em um batch, recuperação e restore_only |
| `79_finalize_operation.yml` | Isolamento de auxiliar com falha, liberação de recursos e status final |
| `80_collect_logs.yml`, `81_report_rows.yml`, `90_build_report.yml` | Logs por etapa, consolidação, HTML, set_stats e status |
| `85_publish_cifs.yml` | Publicação dos logs via PowerShell inline |
| `88_cleanup_cifs_backup.yml` | Cleanup opcional do backup consumido após sucesso global |
| `vars/main.yml` | Funções compartilhadas (SQL, SMB, locks, serialização e comparação); não define o fluxo operacional |
| `files/sql/capture_security.sql` | Consulta original de captura de segurança |

A V2 segue os fluxos `backup.yml` e `restore.yml` com `block/rescue/always`, conforme PostgreSQL Manager e Oracle Manager. PowerShell é escrito diretamente nas tasks, sem arquivos `.ps1` externos, mantendo helpers comuns em `vars/main.yml` para evitar duplicação. A refatoração aumenta a quantidade de sessões WinRM e transfere contexto entre tasks, mas cada operação importante aparece no output AAP. As etapas de reconstrução de segurança e cutover permanecem agrupadas por consistência. O SQL dinâmico continua produzido pelo PowerShell; não há Python dentro de tasks.

## 10. Validação / LAB

Primeiro recuperar LAB existente (licença, Windows, SQL, AD, WinRM, SMB). Não foi realizada instalação ou alteração no LAB. Preparar profile real e rodar os casos de `tests/PLANO_LAB.md`, especialmente diferenças de SID e segurança de PRD/HML. Não liberar ao cliente até validar funcionalmente todos os cenários suportados, falhas e volume representativo.

Referências oficiais:
- https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/copy-only-backups-sql-server
- https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-arguments-transact-sql
- https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-permissions-transact-sql
- https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-authorization-transact-sql
- https://learn.microsoft.com/en-us/sql/relational-databases/databases/rename-a-database
- https://learn.microsoft.com/en-us/powershell/module/sqlserver/invoke-sqlcmd



## V2 — cuidados novos de concorrência e recuperação

- Não executar V1.2 e V2 simultaneamente: os mecanismos de coordenação são diferentes. Desabilitar concorrência entre jobs de um mesmo catálogo quando cleanup estiver habilitado; as reservas não cobrem destinos que ainda não começaram.
- Criar `%ProgramData%\SQLServer_Manager\locks` com ACL restrita antes da homologação; a conta Machine deve conseguir criar, ler e remover seus locks. Não conceder escrita a usuários não confiáveis.
- Em cancelamento, perda de WinRM, crash ou recuperação incerta, consultar jobs AAP e sessões SQL (`sys.dm_exec_requests`), `sys.databases`, `sys.master_files` e o catálogo. Somente após confirmar que não há operação ativa e que o destino está consistente, DBA pode remover o arquivo de lock correspondente e a reserva `.lease.<token>` da execução afetada. Nunca limpar em massa nem remover o guard `.lock` em uso. Se o retorno se perder na criação do lock, o relatório pode não saber o caminho exato: identificar pelo conteúdo/token e pelo hash SHA256 de `INSTANCE|DATABASE` em maiúsculas.
- Snapshots em base64 são transportados entre tasks (não é criptografia); não adicionar `debug: var=ssm_state` nem cache persistente. Os logs operacionais não incluem snapshots, mas nomes de objetos e mensagens SQL podem conter informações sensíveis.
- A política de cleanup local e a seleção `latest` por destino foram preservadas da V1.2. O tempo de transferência continua apenas referência de aviso; timezone continua fixo no controller. Alterações dessas políticas ficam para etapa posterior.
- Não houve teste funcional Windows/SQL/AAP nesta entrega. Homologar lock entre sessões, reservas paralelas, falhas de transporte, segurança, cutover e relatório antes de produção.
