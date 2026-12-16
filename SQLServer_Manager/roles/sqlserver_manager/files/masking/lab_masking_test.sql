IF DB_NAME() <> N'DB_TU_new'
BEGIN
    THROW 50001, 'Base incorreta para o teste de masking.', 1;
END;

UPDATE dbo.Clientes
SET Nome = 'Cliente Mascarado 01'
WHERE ID = 1;

IF @@ROWCOUNT <> 1
BEGIN
    THROW 50002, 'Registro de teste de masking nao encontrado.', 1;
END;
