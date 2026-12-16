-- Captura estruturada. Executar no contexto da base, com visibilidade sysadmin.
-- Identidades e securables são nomes, não principal_id/object_id (mudam no restore).
-- Colecoes sem registros devem retornar [] (e nao null).
SET NOCOUNT ON;
SELECT (
    SELECT
        (SELECT sp.name FROM sys.databases d LEFT JOIN sys.server_principals sp ON d.owner_sid=sp.sid WHERE d.database_id=DB_ID()) AS owner_login,
        (SELECT CONVERT(varchar(172),owner_sid,1) FROM sys.databases WHERE database_id=DB_ID()) AS owner_sid,
        JSON_QUERY(ISNULL((SELECT p.name,p.type,p.authentication_type_desc AS authentication,
            sp.name AS login_name, CONVERT(varchar(172),p.sid,1) AS sid,p.default_schema_name AS default_schema
            FROM sys.database_principals p LEFT JOIN sys.server_principals sp ON p.sid=sp.sid AND sp.type IN ('S','U','G')
            WHERE p.principal_id>4 AND p.type IN ('S','U','G')
            ORDER BY p.name FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS users,
        JSON_QUERY(ISNULL((SELECT p.name, owner.name AS owner_name
            FROM sys.database_principals p LEFT JOIN sys.database_principals owner ON p.owning_principal_id=owner.principal_id
            WHERE p.type='R' AND p.is_fixed_role=0 AND p.name<>'public'
            ORDER BY p.name FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS roles,
        JSON_QUERY(ISNULL((SELECT r.name AS role_name,m.name AS member_name
            FROM sys.database_role_members rm JOIN sys.database_principals r ON rm.role_principal_id=r.principal_id
            JOIN sys.database_principals m ON rm.member_principal_id=m.principal_id
            ORDER BY r.name,m.name FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS members,
        JSON_QUERY(ISNULL((SELECT s.name, p.name AS owner_name
            FROM sys.schemas s LEFT JOIN sys.database_principals p ON s.principal_id=p.principal_id
            ORDER BY s.name FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS schemas,
        JSON_QUERY(ISNULL((SELECT s.name AS schema_name,o.name AS object_name,p.name AS owner_name
            FROM sys.objects o JOIN sys.schemas s ON s.schema_id=o.schema_id
            JOIN sys.database_principals p ON p.principal_id=o.principal_id
            WHERE o.is_ms_shipped=0 AND o.principal_id IS NOT NULL
            ORDER BY s.name,o.name FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS objects,
        JSON_QUERY(ISNULL((SELECT dp.class,dp.state,dp.permission_name,grantee.name AS grantee,grantor.name AS grantor,
            CASE WHEN dp.class=3 THEN sch.name WHEN dp.class=1 THEN os.name END AS schema_name,
            obj.name AS object_name,col.name AS column_name,CASE WHEN dp.minor_id=0 THEN 0 ELSE 1 END AS minor_id
            FROM sys.database_permissions dp
            LEFT JOIN sys.database_principals grantee ON grantee.principal_id=dp.grantee_principal_id
            LEFT JOIN sys.database_principals grantor ON grantor.principal_id=dp.grantor_principal_id
            LEFT JOIN sys.schemas sch ON dp.class=3 AND dp.major_id=sch.schema_id
            LEFT JOIN sys.all_objects obj ON dp.class=1 AND dp.major_id=obj.object_id
            LEFT JOIN sys.schemas os ON obj.schema_id=os.schema_id
            LEFT JOIN sys.all_columns col ON dp.class=1 AND dp.major_id=col.object_id AND dp.minor_id=col.column_id
            WHERE NOT ((dp.class=1 AND dp.major_id<0) OR dp.grantee_principal_id IN (1,3,4))
            ORDER BY dp.class,grantee.name,grantor.name,sch.name,os.name,obj.name,col.name,dp.permission_name,dp.state
            FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS permissions,
        -- Permissoes internas: somente comparar, nunca reconstruir via GRANT/REVOKE.
        -- IDs negativos identificam objetos do sistema; principals 1,3,4 sao dbo, INFORMATION_SCHEMA e sys.
        JSON_QUERY(ISNULL((SELECT dp.class,dp.state,dp.permission_name,
            grantee.name AS grantee,grantor.name AS grantor,
            dp.major_id,dp.minor_id,
            CASE WHEN dp.class=3 THEN sch.name WHEN dp.class=1 THEN os.name END AS schema_name,
            obj.name AS object_name,col.name AS column_name
            FROM sys.database_permissions dp
            LEFT JOIN sys.database_principals grantee ON grantee.principal_id=dp.grantee_principal_id
            LEFT JOIN sys.database_principals grantor ON grantor.principal_id=dp.grantor_principal_id
            LEFT JOIN sys.schemas sch ON dp.class=3 AND dp.major_id=sch.schema_id
            LEFT JOIN sys.all_objects obj ON dp.class=1 AND dp.major_id=obj.object_id
            LEFT JOIN sys.schemas os ON obj.schema_id=os.schema_id
            LEFT JOIN sys.all_columns col ON dp.class=1 AND dp.major_id=col.object_id AND dp.minor_id=col.column_id
            WHERE (dp.class=1 AND dp.major_id<0) OR dp.grantee_principal_id IN (1,3,4)
            ORDER BY dp.class,dp.major_id,dp.minor_id,grantee.name,grantor.name,dp.permission_name,dp.state
            FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS system_permissions,
        -- Normalizar a collation dos detalhes de diagnóstico antes do UNION ALL.
        JSON_QUERY(ISNULL((SELECT feature, detail FROM (
            SELECT 'PRINCIPAL' AS feature, p.name COLLATE DATABASE_DEFAULT AS detail FROM sys.database_principals p
                WHERE p.principal_id>4 AND (p.type NOT IN ('S','U','G','R') OR (p.type='S' AND p.authentication_type_desc<>'INSTANCE') OR (p.type IN ('U','G') AND p.authentication_type_desc<>'WINDOWS'))
            UNION ALL SELECT 'PERMISSION_CLASS', CONVERT(nvarchar(128),class_desc) COLLATE DATABASE_DEFAULT FROM sys.database_permissions WHERE class NOT IN (0,1,3)
            UNION ALL SELECT 'NON_DBO_GRANTOR', p.name COLLATE DATABASE_DEFAULT FROM sys.database_permissions d JOIN sys.database_principals p ON d.grantor_principal_id=p.principal_id WHERE p.name<>'dbo'
            UNION ALL SELECT 'EXECUTE_AS', COALESCE(OBJECT_NAME(object_id),'?') COLLATE DATABASE_DEFAULT FROM sys.sql_modules WHERE execute_as_principal_id IS NOT NULL
            UNION ALL SELECT 'ENCRYPTED_MODULE', COALESCE(OBJECT_NAME(object_id),'?') COLLATE DATABASE_DEFAULT FROM sys.sql_modules WHERE definition IS NULL
            UNION ALL SELECT 'SIGNED_MODULE', CONVERT(nvarchar(128),major_id) COLLATE DATABASE_DEFAULT FROM sys.crypt_properties WHERE class=1
            UNION ALL SELECT 'CERTIFICATE', name COLLATE DATABASE_DEFAULT FROM sys.certificates WHERE name NOT LIKE '##MS[_]%'
            UNION ALL SELECT 'ASYMMETRIC_KEY', name COLLATE DATABASE_DEFAULT FROM sys.asymmetric_keys WHERE name NOT LIKE '##MS[_]%'
            UNION ALL SELECT 'SYMMETRIC_KEY', name COLLATE DATABASE_DEFAULT FROM sys.symmetric_keys
            UNION ALL SELECT 'SCOPED_CREDENTIAL', name COLLATE DATABASE_DEFAULT FROM sys.database_scoped_credentials
            UNION ALL SELECT 'EXTERNAL_SOURCE', name COLLATE DATABASE_DEFAULT FROM sys.external_data_sources
            UNION ALL SELECT 'ROW_LEVEL_SECURITY', name COLLATE DATABASE_DEFAULT FROM sys.security_policies
            UNION ALL SELECT 'DATABASE_TRIGGER', name COLLATE DATABASE_DEFAULT FROM sys.triggers WHERE parent_class=0 AND is_ms_shipped=0
            UNION ALL SELECT 'CLR_ASSEMBLY', name COLLATE DATABASE_DEFAULT FROM sys.assemblies WHERE is_user_defined=1
            UNION ALL SELECT 'COLUMN_MASTER_KEY', name COLLATE DATABASE_DEFAULT FROM sys.column_master_keys
            UNION ALL SELECT 'DATABASE_AUDIT', name COLLATE DATABASE_DEFAULT FROM sys.database_audit_specifications
            UNION ALL SELECT 'CUSTOM_TYPE_OWNER', name COLLATE DATABASE_DEFAULT FROM sys.types WHERE is_user_defined=1 AND principal_id IS NOT NULL
            UNION ALL SELECT 'XML_SCHEMA_OWNER', name COLLATE DATABASE_DEFAULT FROM sys.xml_schema_collections WHERE principal_id IS NOT NULL AND xml_collection_id>1
            UNION ALL SELECT 'MASKED_COLUMN', (OBJECT_NAME(object_id) COLLATE DATABASE_DEFAULT) + N'.' + (name COLLATE DATABASE_DEFAULT) FROM sys.masked_columns WHERE is_masked=1
        ) unsupported ORDER BY feature,detail FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS unsupported
    FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
) AS JsonData;