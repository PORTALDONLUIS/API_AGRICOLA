/* Nueva cartilla Packing Paletizado (Calidad). No modifica la cartilla Uva existente.
   Ejecutar en APP_AGRICOLA antes de habilitar la nueva versión de la API/app.
   Copia solo las asignaciones activas de Packing Paletizado uva.
   El catálogo y la plantilla se crean de forma idempotente. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_NAME() <> N'APP_AGRICOLA'
    THROW 51330, 'Base incorrecta; se requiere APP_AGRICOLA.', 1;

BEGIN TRY
    BEGIN TRANSACTION;

    IF OBJECT_ID(N'dbo.CartillaPackingCalidadCatalogo', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.CartillaPackingCalidadCatalogo (
            CatalogoId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_CartillaPackingCalidadCatalogo PRIMARY KEY,
            Tipo NVARCHAR(32) NOT NULL,
            Valor NVARCHAR(160) NULL,
            Fundo NVARCHAR(160) NULL,
            CodigoLugarProduccion NVARCHAR(80) NULL,
            CreadoPorUserId INT NOT NULL,
            Activo BIT NOT NULL CONSTRAINT DF_CPCC_Activo DEFAULT (1),
            CreadoEn DATETIME2(0) NOT NULL CONSTRAINT DF_CPCC_CreadoEn DEFAULT (SYSDATETIME())
        );
        CREATE INDEX IX_CPCC_Tipo_Activo ON dbo.CartillaPackingCalidadCatalogo(Tipo, Activo);
    END;

    IF EXISTS (SELECT 1 FROM sys.check_constraints
               WHERE parent_object_id = OBJECT_ID(N'dbo.CartillaPackingCalidadCatalogo')
                 AND name = N'CK_CPCC_Tipo')
        ALTER TABLE dbo.CartillaPackingCalidadCatalogo DROP CONSTRAINT CK_CPCC_Tipo;
    IF EXISTS (SELECT 1 FROM sys.check_constraints
               WHERE parent_object_id = OBJECT_ID(N'dbo.CartillaPackingCalidadCatalogo')
                 AND name = N'CK_CPCC_Contenido')
        ALTER TABLE dbo.CartillaPackingCalidadCatalogo DROP CONSTRAINT CK_CPCC_Contenido;

    ALTER TABLE dbo.CartillaPackingCalidadCatalogo WITH CHECK ADD CONSTRAINT CK_CPCC_Tipo
        CHECK (Tipo IN (N'PLANTA', N'CONTROL_CALIDAD', N'LUGAR_PRODUCCION',
                       N'CODIGO_LUGAR', N'ETIQUETA', N'ENVASE', N'CATEGORIA',
                       N'CALIBRE', N'COLOR', N'DESTINO'));
    ALTER TABLE dbo.CartillaPackingCalidadCatalogo WITH CHECK ADD CONSTRAINT CK_CPCC_Contenido
        CHECK (
            (Tipo <> N'LUGAR_PRODUCCION' AND NULLIF(LTRIM(RTRIM(Valor)), N'') IS NOT NULL)
            OR (Tipo = N'LUGAR_PRODUCCION'
                AND NULLIF(LTRIM(RTRIM(Fundo)), N'') IS NOT NULL
                AND NULLIF(LTRIM(RTRIM(CodigoLugarProduccion)), N'') IS NOT NULL)
        );

    DECLARE @catalogSeed TABLE(Tipo NVARCHAR(32), Valor NVARCHAR(160));
    INSERT @catalogSeed(Tipo, Valor) VALUES
        (N'CODIGO_LUGAR', N'016-00929-02'),
        (N'ETIQUETA', N'MUSCAT TREAS'),
        (N'ENVASE', N'CARTON 5.0 KG. CLM-1.1LB'),
        (N'CATEGORIA', N'CATEGORIA 1'),
        (N'CALIBRE', N'XL'),
        (N'COLOR', N'VC'),
        (N'DESTINO', N'TAIWAN, PROVINCIA DE CHINA');
    INSERT dbo.CartillaPackingCalidadCatalogo
        (Tipo, Valor, CreadoPorUserId, Activo, CreadoEn)
    SELECT s.Tipo, s.Valor, 0, 1, SYSDATETIME()
    FROM @catalogSeed s
    WHERE NOT EXISTS (
        SELECT 1 FROM dbo.CartillaPackingCalidadCatalogo c WITH (UPDLOCK, HOLDLOCK)
        WHERE c.Tipo = s.Tipo AND c.Valor = s.Valor AND c.Activo = 1
    );

    DECLARE @area INT, @oldId INT, @newId INT, @now DATETIME2(0) = SYSDATETIME();
    IF (SELECT COUNT(*) FROM dbo.AREA
        WHERE UPPER(LTRIM(RTRIM(nombre_area))) = N'CALIDAD') <> 1
        THROW 51331, 'No se encontró un área Calidad única.', 1;
    SELECT @area = id_area FROM dbo.AREA
    WHERE UPPER(LTRIM(RTRIM(nombre_area))) = N'CALIDAD';
    IF (SELECT COUNT(*) FROM dbo.Plantilla
        WHERE Codigo = N'cartilla_packing_paletizado_uva_calidad'
          AND IsActive = 1 AND DeletedAt IS NULL) <> 1
        THROW 51332, 'Se requiere una sola cartilla Packing Paletizado uva activa.', 1;
    SELECT @oldId = PlantillaId FROM dbo.Plantilla
    WHERE Codigo = N'cartilla_packing_paletizado_uva_calidad' AND IsActive = 1 AND DeletedAt IS NULL;
    IF (SELECT COUNT(*) FROM dbo.Plantilla
        WHERE Codigo = N'cartilla_packing_paletizado_calidad') > 1
        THROW 51336, 'Hay códigos duplicados de la nueva cartilla.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Plantilla
               WHERE Codigo = N'cartilla_packing_paletizado_calidad' AND Version <> 1)
        THROW 51333, 'La nueva plantilla existe con una versión distinta.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.Plantilla WITH (UPDLOCK, HOLDLOCK)
                   WHERE Codigo = N'cartilla_packing_paletizado_calidad')
        INSERT dbo.Plantilla
            (Codigo, Nombre, Descripcion, PayloadJson, Version, IsActive, UpdatedAt, DeletedAt)
        VALUES
            (N'cartilla_packing_paletizado_calidad', N'Cartilla Packing Paletizado - Calidad',
             N'Registro de paletas con presentación, destino y evidencias fotográficas',
             N'{"headerKeys":["loteId","campaniaId"],"payloadVersion":1}',
             1, 1, @now, NULL);
    SELECT @newId = PlantillaId FROM dbo.Plantilla
    WHERE Codigo = N'cartilla_packing_paletizado_calidad';
    IF @newId IS NULL
        THROW 51334, 'No se pudo crear la nueva plantilla.', 1;
    UPDATE dbo.Plantilla SET IsActive = 1, DeletedAt = NULL, UpdatedAt = @now
    WHERE PlantillaId = @newId;

    IF EXISTS (SELECT 1 FROM dbo.area_plantilla
               WHERE id_plantilla = @newId AND id_area <> @area AND is_active = 1)
        THROW 51335, 'La nueva plantilla ya está vinculada a otra área activa.', 1;
    IF (SELECT COUNT(*) FROM dbo.area_plantilla
        WHERE id_plantilla = @newId AND id_area = @area) > 1
        THROW 51337, 'Hay vínculos duplicados de la nueva cartilla con Calidad.', 1;
    UPDATE dbo.area_plantilla SET is_active = 1, updated_at = @now
    WHERE id_plantilla = @newId AND id_area = @area AND is_active = 0;
    IF NOT EXISTS (SELECT 1 FROM dbo.area_plantilla WITH (UPDLOCK, HOLDLOCK)
                   WHERE id_plantilla = @newId AND id_area = @area)
        INSERT dbo.area_plantilla
            (id_area, id_plantilla, orden, is_active, created_at, updated_at)
        VALUES (@area, @newId, 99, 1, @now, @now);

    DECLARE @fields TABLE (
        JsonKey NVARCHAR(100) PRIMARY KEY, Label NVARCHAR(200), DataType NVARCHAR(30),
        Seccion NVARCHAR(100), Orden INT, Visible BIT, Filtro BIT, Agrupable BIT, Requerido BIT
    );
    INSERT @fields VALUES
        (N'loteId', N'Lote', N'int', N'DATOS GENERALES', 1, 1, 1, 1, 1),
        (N'variedad', N'Variedad', N'int', N'DATOS GENERALES', 2, 1, 1, 1, 1),
        (N'campaniaId', N'Campaña', N'string', N'DATOS GENERALES', 3, 1, 1, 0, 1),
        (N'totalCajas', N'Total Cajas', N'int', N'DATOS GENERALES', 4, 1, 0, 0, 1),
        (N'motivoPallet', N'Motivo Pallet', N'string', N'DATOS GENERALES', 5, 1, 1, 1, 1),
        (N'codigoLugarProduccion', N'Cod. Lugar Producción', N'string', N'PRESENTACIÓN', 6, 1, 1, 1, 1),
        (N'etiqueta', N'Etiqueta', N'string', N'PRESENTACIÓN', 7, 1, 1, 1, 1),
        (N'envase', N'Envase', N'string', N'PRESENTACIÓN', 8, 1, 1, 1, 1),
        (N'categoria', N'Categoría', N'string', N'PRESENTACIÓN', 9, 1, 1, 1, 1),
        (N'calibre', N'Calibre', N'string', N'PRESENTACIÓN', 10, 1, 1, 1, 1),
        (N'color', N'Color', N'string', N'PRESENTACIÓN', 11, 1, 1, 1, 1),
        (N'numeroPaleta', N'N.° Paleta', N'string', N'PRESENTACIÓN', 12, 1, 0, 0, 1),
        (N'destino', N'Destino', N'string', N'PRESENTACIÓN', 13, 1, 1, 1, 1),
        (N'horaRegistroPaleta', N'Hora de Registro Paleta', N'string', N'PRESENTACIÓN', 14, 1, 0, 0, 1),
        (N'observaciones', N'Observaciones', N'string', N'OBSERVACIONES', 15, 1, 0, 0, 0),
        (N'foto1', N'Foto 1', N'string', N'EVIDENCIAS FOTOGRÁFICAS', 16, 0, 0, 0, 0),
        (N'foto2', N'Foto 2', N'string', N'EVIDENCIAS FOTOGRÁFICAS', 17, 0, 0, 0, 0),
        (N'foto3', N'Foto 3', N'string', N'EVIDENCIAS FOTOGRÁFICAS', 18, 0, 0, 0, 0);
    INSERT dbo.PlantillaCampo
        (PlantillaId, JsonKey, Label, DataType, Seccion, Orden, EsVisibleTabla,
         EsFiltro, EsKpi, EsAgrupable, EsRequerido, EsActivo, CreatedAt, UpdatedAt)
    SELECT @newId, f.JsonKey, f.Label, f.DataType, f.Seccion, f.Orden,
           f.Visible, f.Filtro, 0, f.Agrupable, f.Requerido, 1, @now, @now
    FROM @fields f
    WHERE NOT EXISTS (SELECT 1 FROM dbo.PlantillaCampo c WITH (UPDLOCK, HOLDLOCK)
                      WHERE c.PlantillaId = @newId AND c.JsonKey = f.JsonKey);
    UPDATE c SET Label = f.Label, DataType = f.DataType, Seccion = f.Seccion,
                 Orden = f.Orden, EsVisibleTabla = f.Visible, EsFiltro = f.Filtro,
                 EsKpi = 0, EsAgrupable = f.Agrupable, EsRequerido = f.Requerido,
                 EsActivo = 1, UpdatedAt = @now
    FROM dbo.PlantillaCampo c JOIN @fields f ON f.JsonKey = c.JsonKey
    WHERE c.PlantillaId = @newId;

    IF NOT EXISTS (SELECT 1 FROM dbo.UserPlantilla
                   WHERE PlantillaId = @oldId AND Estado = N'Activo' AND DeletedAt IS NULL)
        THROW 51338, 'La cartilla anterior no tiene usuarios activos para copiar.', 1;
    INSERT dbo.UserPlantilla
        (UserId, PlantillaId, Estado, AssignedAt, UpdatedAt, DeletedAt)
    SELECT DISTINCT u.UserId, @newId, N'Activo', @now, @now, NULL
    FROM dbo.UserPlantilla u
    WHERE u.PlantillaId = @oldId AND u.Estado = N'Activo' AND u.DeletedAt IS NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.UserPlantilla existing WITH (UPDLOCK, HOLDLOCK)
                      WHERE existing.UserId = u.UserId AND existing.PlantillaId = @newId);
    UPDATE n SET Estado = N'Activo', DeletedAt = NULL, UpdatedAt = @now
    FROM dbo.UserPlantilla n
    JOIN dbo.UserPlantilla o ON o.UserId = n.UserId
    WHERE n.PlantillaId = @newId AND o.PlantillaId = @oldId
      AND o.Estado = N'Activo' AND o.DeletedAt IS NULL;

    COMMIT TRANSACTION;
    SELECT @newId AS PlantillaId, N'cartilla_packing_paletizado_calidad' AS Codigo;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
