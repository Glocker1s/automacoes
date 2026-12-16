IF DB_NAME() <> N'DB_TU_new'
BEGIN
    THROW 50003, 'Base incorreta para o teste de pos-restore.', 1;
END;

UPDATE dbo.Clientes
SET Ambiente = 'TU_POS_RESTORE'
WHERE ID = 1;

IF @@ROWCOUNT <> 1
BEGIN
    THROW 50004, 'Registro de teste de pos-restore nao encontrado.', 1;
END;