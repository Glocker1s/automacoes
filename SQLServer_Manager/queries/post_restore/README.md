# Pós-restore (opcional)

Adicione aqui scripts `.sql` confiáveis, aprovados e versionados para masking ou limpeza específica da base. Liste os nomes em `restore.post_restore_sql_files` no profile/host.

Um batch T-SQL por arquivo; não usar GO, USE, comandos sqlcmd, nomes de outras bases, alterações de segurança ou acesso a sistemas externos. O contexto inicial é a auxiliar. A checagem textual de GO/USE não é sandbox; o código roda com sysadmin. Revise antes de autorizar. O fluxo valida novamente a segurança após os scripts. Nenhum script de masking é fornecido ou executado por padrão. Preserve data (captura e reinserção de tabelas HML) não foi implementado na V1.
