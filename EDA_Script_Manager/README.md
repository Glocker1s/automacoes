# EDA Script Manager 1.2

Implanta e administra monitores Shell executados pelo cron em Linux via Ansible. O primeiro perfil é `pg_cpu_postmaster`. O script é o mesmo do pacote do cliente e lê o log existente. A instalação não altera o coletor do DBA, o PostgreSQL, o Event Stream, a Activation ou o Workflow de alerta.

## Configuração no Controller

O Manager usa apenas Event Stream. Cada deploy recebe uma URL HTTPS e um token. No EDA, associe a fonte `webhook_in` da Activation do Postmaster ao Event Stream correspondente e habilite o encaminhamento. A permissão da Activation para lançar o Workflow usa a credencial de acesso ao Controller.

### Um tipo de credencial para todos os ambientes

No Controller, cadastre uma vez o tipo personalizado **EDA Event Stream** com `aap/credential_inputs.yml` em Input configuration e `aap/credential_injectors.yml` em Injector configuration. Crie uma credencial por monitoramento e ambiente. Exemplo para o Postmaster de laboratório.

| Campo | Valor |
|---|---|
| URL HTTPS do Event Stream | URL completa copiada do EDA, terminada em /post/ |
| Token do Event Stream | Valor puro, sem o prefixo Bearer |

O injector fornece `ESM_STREAM_URL` e `ESM_STREAM_TOKEN`. O deploy valida o formato da URL e do token. Ambiente e monitoramento continuam no Survey. O playbook não confere se o Event Stream escolhido corresponde ao ambiente e ao monitor. Confira a associação da credencial no Job Template antes de implantar. O token é gravado no .env do host com modo 0600. Para rotacioná-lo, atualize a credencial e refaça o deploy.

O mesmo tipo pode ser usado em vários Job Templates. Associe apenas uma credencial desse tipo a cada um. Para simplificar permissões, use um JT por combinação de monitor e ambiente, todos com o mesmo playbook, e fixe as escolhas do Survey. Se optar por um único JT para vários monitores, configure a escolha da credencial no lançamento e valide as permissões do operador. A seleção no Survey não troca a credencial do Controller automaticamente.

### Atualização para a versão 1.2

Sincronize o projeto no Controller. As credenciais da v1.1 que já injetam URL e token continuam funcionando. O playbook ignora os dois campos extras. Para exibir somente URL e token no AAP, use os dois arquivos de configuração desta versão ao cadastrar o tipo. Se o tipo antigo estiver em uso em outros projetos, crie o tipo simplificado separadamente e troque a credencial apenas nos templates deste Manager. O Survey da v1.1 permanece igual.

Para quem parte da v1.0, substitua os injectors específicos de ambiente pelo injector comum, atualize o Survey e execute deploy para aplicar o novo formato do cron e do .env. O deploy ativa o monitor, inclusive se estava desabilitado. O state existente é preservado. O Shell do Postmaster permanece o mesmo e usa o limite padrão de 80% quando LIMITE está ausente.

### Inventário e hosts dinâmicos

Selecione um inventário de apoio com `localhost` e `ansible_connection: local` definido somente nesse host. Veja `lab/inventory.ini`. Mantenha Limit vazio e Job Slicing em 1. Tanto o Manager quanto o simulador criam seus alvos via `ansible.builtin.add_host` durante o job. Nenhuma entrada é persistida no inventário do Controller.

O Survey aceita as chaves de `environments.<ambiente>.hosts` no perfil. Se o nome não resolver no DNS do Execution Environment, informe o endereço SSH no próprio perfil. Exemplo fictício de uma entrada dentro de `hosts`:

```yaml
AG-MZ-FL-BD-03B:
  ansible_host: 192.0.2.10
  log: /var/log/pg_postmaster_cpu/postmaster_prod_03b.log
```

O acesso usa o endereço do perfil ou, se omitido, a própria chave. Migre os aliases que antes dependiam de ansible_host no inventário. O nome de alerta continua sendo hostname ou a chave do perfil. Confira o DNS, a conectividade SSH do EE e o sudo da credencial Machine. Restrinja edição de perfis e variáveis extras aos administradores.

## Primeiro teste no AAP

A VM de simulação está fixada em **192.168.122.34**. Se mudar, ajuste a chave em `vars/pg_cpu_postmaster.yml`, todas as referências em `lab/simulate.yml` e o padrão do Survey. Use uma VM exclusiva de laboratório.

1. Extraia a pasta no projeto Git e sincronize o Project do Controller. Use um Execution Environment com ansible-core. As tasks utilizam somente módulos built-in.
2. Na VM RHEL, confira `sudo systemctl is-active crond`, `sudo systemctl is-enabled crond`, `sudo crontab -l` e `sudo ls /etc/cron.d`. O playbook confere o crond ativo e habilitado. A imagem do servidor deve fornecer crontab, logrotate, bash, curl, flock e utilitários básicos. O Manager não percorre uma lista de dependências. Uma ferramenta ausente pode ser percebida somente na execução do monitor. Caso falte cronie ou logrotate, instale os pacotes conforme o padrão do LAB. O Manager não muda o serviço global.
3. Caso ainda existam as duas chamadas antigas de `cpu_watch_lab.sh`, salve uma cópia do crontab e comente apenas essas chamadas. Confira também /etc/crontab e /etc/cron.d. O deploy bloqueia chamadas diretas conhecidas nesses locais e no crontab do root. Verifique separadamente wrappers, timers e crontabs de outros usuários. Para um teste controlado, pause o simulador contínuo antigo se estiver rodando.
4. Cadastre a credencial do Postmaster LAB conforme as instruções acima. Confira a Activation e o encaminhamento no EDA.
5. Crie o Job Template **EDA Script Manager LAB** com `EDA_Script_Manager/playbook.yml`, credencial Machine com sudo e a credencial do passo 4. Não preencha Limit. A seleção é feita por survey_hosts e o Controller executa etapas em localhost. Desabilite execuções simultâneas do mesmo template e não habilite variáveis extras livres para operadores.
6. Configure o Survey conforme `aap/survey_lab.json`. O JSON é a especificação do survey_spec para a API. Pela interface, cadastre as cinco perguntas da tabela abaixo. O Survey fornecido oferece apenas LAB.
7. Crie um segundo Job Template **Simular CPU LAB** com `EDA_Script_Manager/lab/simulate.yml`, o inventário de LAB e somente a credencial Machine com sudo. Configure `lab_cpu` no Survey como inteiro de 0 a 999, padrão 12. Cada execução adiciona uma linha simulada. Não gera carga real e não instala serviço.

| Pergunta | Variável | Tipo | Valor para o primeiro deploy |
|---|---|---|---|
| Ação | esm_action | Múltipla escolha | deploy |
| Monitoramento | esm_monitor | Múltipla escolha | pg_cpu_postmaster |
| Ambiente | esm_env | Múltipla escolha | LAB |
| Servidores | survey_hosts | Área de texto | 192.168.122.34 |
| Motivo | esm_reason | Texto | Primeiro teste do monitor de CPU |

Use as chaves do perfil separadas por vírgula, espaço ou quebra de linha. O playbook rejeita grupos, curingas, hosts desconhecidos e seleção vazia. No Survey, configure o motivo como opcional, com mínimo 0. Para status, o relatório assume Consulta quando o motivo está vazio. As outras quatro ações exigem motivo preenchido no playbook.

**TLS no CRC.** Prefira uma CA confiável. Se o certificado do CRC for autoassinado e a confiança ainda não estiver configurada, o administrador pode definir `esm_lab_tls_insecure: true` nas variáveis do JT exclusivo de LAB e executar deploy. A opção é bloqueada em PRD. Caso o CRC ainda use o encaminhamento na porta 8443, preserve o nome DNS do certificado e a porta do encaminhamento na URL do Event Stream. Não use a porta interna do rulebook.

### Agendamentos

O perfil usa o curinga Bash `*cpu[._]watch*.sh` em `conflict_pattern`. O asterisco aceita zero ou mais caracteres. O trecho `[._]` aceita ponto ou sublinhado. A comparação considera o nome do arquivo, sem diretório. Ela cobre cpu_watch.sh, cpu_watch_lab.sh, esm_cpu_watch_lab.sh e cpu.watch.sh. Um nome semelhante pode gerar bloqueio preventivo. Se o ambiente usar somente sublinhado, `*cpu_watch*.sh` restringe a busca. O teste considera palavras de linhas ativas, sem interpretar a sintaxe completa do Shell.

O arquivo de cron é dedicado ao Manager. Cada deploy, enable ou disable grava o conjunto atual em uma única operação, o que elimina horários obsoletos. Não inclua tarefas de terceiros nele. A consulta aceita comentários comuns, mudanças de ordem e espaçamento, mas acusa comandos extras, duplicados, ausentes ou alterados. A identificação .managed continua obrigatória para administrar uma instalação existente.

## Roteiro de homologação

| Ordem | Job e entrada | Resultado esperado |
|---|---|---|
| 1 | Simular CPU LAB com 12 | Cria o log se necessário e acrescenta uma leitura normal. |
| 2 | Manager com status | Em instalação nova, mostra Ausente e não altera arquivos. |
| 3 | Manager com deploy | Instala script, .env, logrotate e dois disparos. O primeiro uso grava a posição no fim do log. |
| 4 | Repetir deploy sem mudanças | Esperado changed=0. Não reinicializa o state. |
| 5 | Simular CPU LAB com 80 | Aguarde até um minuto. A posição avança sem POST para essa leitura. |
| 6 | Simular CPU LAB com 85 | Aguarde até um minuto. Verifique o POST do host LAB-PG-03B e da instância valemobi_master. |
| 7 | Manager com disable, depois status | As duas entradas ficam comentadas. Um processo já iniciado pode terminar. |
| 8 | Simular CPU LAB com 12, aguardar um minuto e usar enable | A posição fica parada enquanto desabilitado e avança na próxima leitura. |
| 9 | Manager com remove, depois status | O cron, o script, a configuração e a regra do logrotate são removidos. State e logs permanecem. |

O nome enviado pelo simulador evita que o alerta pareça vir do servidor de produção. A ação deploy sempre ativa o cron, inclusive se antes estava desabilitado. Uma reinstalação preserva o state e pode processar leituras acumuladas durante a pausa. Verifique a fila antes de reativar. Não execute a simulação contra um log real.

### Conferência na VM

```bash
sudo cat /etc/cron.d/esm_pg_cpu_lab
sudo stat -c '%a %U %n' /etc/esm_pg_cpu_lab/cpu_watch.env
sudo cat /var/lib/esm_pg_cpu_lab/cpu_watch.state
sudo tail -n 10 /var/log/pg_postmaster_cpu/postmaster_prod_03b.log
sudo tail -n 20 /var/log/esm_pg_cpu_lab.log
sudo journalctl -u crond -n 20 --no-pager
```

O log operacional pode ficar vazio enquanto não houver erros ou eventos acima do limite. O arquivo .env contém o token. Evite exibir o conteúdo em sessões gravadas. O script original passa o cabeçalho de autenticação ao curl por argumento. Antes de PRD, avalie a visibilidade de processos no servidor e a política local de segredos.

O cron chama o script no início do minuto e novamente após sleep 30. A verificação no comando evita novos disparos de uma entrada que ficou aguardando e foi desabilitada. O flock do monitor evita processamento simultâneo. O logrotate aplica a política diária de sete rotações ao log operacional, com maxsize de 10M verificado quando o logrotate roda. Confirme o agendamento do logrotate no sistema.

## Alternativa pela linha de comando

Execute a partir da pasta EDA_Script_Manager com acesso SSH e sudo configurados. Se precisar de senha para sudo, acrescente -K aos comandos. Aponte somente para o Event Stream de laboratório.

```bash
read -r -p 'URL HTTPS do Event Stream LAB > ' ESM_STREAM_URL
read -rs -p 'Token do LAB > ' ESM_STREAM_TOKEN
echo
export ESM_STREAM_URL ESM_STREAM_TOKEN
ansible-playbook -i lab/inventory.ini lab/simulate.yml -e lab_cpu=12
ansible-playbook -i lab/inventory.ini playbook.yml -e 'survey_hosts=192.168.122.34 esm_action=deploy esm_reason=Teste_LAB'
unset ESM_STREAM_TOKEN ESM_STREAM_URL
ansible-playbook -i lab/inventory.ini playbook.yml -e 'survey_hosts=192.168.122.34 esm_action=status'
ansible-playbook -i lab/inventory.ini lab/simulate.yml -e lab_cpu=85
```

## Relatório e diagnóstico

O job mostra o resultado por host e publica send_mail_subject, send_mail_body, send_mail_attachments, os campos send_mail_cifs e esm_results via set_stats. Para receber o relatório, conecte o Job Template corporativo de e-mail ao Manager pela condição Always no Workflow e valide a passagem dos artefatos em sucesso e falha. Erros de entrada anteriores ao início da execução por host encerram a solicitação sem gerar relatório. O envio SMTP fica a cargo do JT corporativo.

A consulta status confere os arquivos locais, a sintaxe do Shell, as entradas do cron e o crond para um monitor ativo. Sucesso com cron Ausente indica consulta concluída em um host sem instalação. Uma implantação bem-sucedida não confirma o recebimento pelo EDA.

| Sintoma | Conferência |
|---|---|
| Sem evento | Verifique log de origem, state, entradas do cron, crond e conectividade HTTPS da VM. |
| Erro 401 ou 403 | Verifique URL e token do Event Stream. Atualize a credencial e faça novo deploy. |
| POST aceito sem novo Workflow | Confira forwarding, Activation, Rule Audit, credencial do Controller e throttle por host e instância. |
| Nó de alerta FAILED | No fluxo anterior, o nó de alerta falhava de propósito para o Grafana. O Manager só sinaliza falhas reais. |
| Instalação manual detectada | Confira o conteúdo e a origem dos arquivos. O Manager não assume nem apaga uma instalação sem identificação. |

O monitor envia um evento por leitura acima de 80. O rulebook anterior limita o Workflow a um disparo por host e instância em 30 minutos. Se um envio falhar, a posição não avança e o lote pode ser reenviado. O script mantém a leitura por número de linhas. Valide a rotação do log do DBA e o custo de leitura dos arquivos grandes antes de PRD.

## Perfis e produção

O valor de `esm_monitor` deve conter apenas letras de A a Z, maiúsculas ou minúsculas, números e sublinhado. O playbook confere se `vars/<esm_monitor>.yml` existe no projeto antes de carregá-lo. Por exemplo, `pg_cpu_postmaster` usa `vars/pg_cpu_postmaster.yml`. Para disponibilizar outro perfil compatível, adicione o arquivo, o script e o template correspondentes ao projeto, sincronize o projeto e inclua o nome sem extensão nas opções do Survey. Não é preciso alterar `defaults/main.yml`.

O perfil define script, template, horários, conflitos e configuração dos hosts. O modelo atual atende scripts que usam ENV_FILE e state com caminho e número de linha. Um monitor com outro formato de persistência exigirá adaptar a inicialização e a validação. O WAL não está incluído nesta versão.

O perfil PRD contém os quatro nomes de servidor e caminhos do pacote anterior. Para uma futura homologação, confira o cadastro, a cadeia TLS, a conta de execução e a propriedade dos diretórios dedicados. Use JT, Survey e credencial exclusivos de PRD com o mesmo tipo e injector. O Manager usa root e ajusta os diretórios de configuração e state para 0700. Os diretórios devem ser exclusivos do monitor. Não reutilize a credencial do LAB.
