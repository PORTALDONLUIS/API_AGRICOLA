-- Consolidación de las 8 plantillas TIC en una sola plantilla unificada: Inventario TIC (cartilla_tic_inventario).
-- 1) Crea/activa la plantilla única cartilla_tic_inventario y la vincula al área TI/TIC en area_plantilla
--    (asignable desde Usuarios App igual que las plantillas de otras áreas).
-- 2) Migra automáticamente a todos los usuarios que tenían alguna plantilla TIC activa (incluido DCULQUI)
--    para asignarles cartilla_tic_inventario.
-- 3) Desasigna las 8 plantillas TIC anteriores de TODOS los usuarios (Estado='Inactivo', DeletedAt=@ahora).
-- 4) Desactiva las 8 plantillas anteriores en area_plantilla (is_active=0) y en Plantilla (IsActive=0, DeletedAt=@ahora)
--    para que no aparezcan ni puedan volver a asignarse desde Usuarios App, y para que la app móvil las retire
--    automáticamente de la caché local al sincronizar.
-- Idempotente y sin borrado destructivo. Ejecutar en la base APP_AGRICOLA.

SET NOCOUNT ON;
SET XACT_ABORT ON;

IF DB_NAME() <> N'APP_AGRICOLA'
    THROW 51240, 'Base incorrecta. Ejecuta este script en la base APP_AGRICOLA.', 1;

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @ahora datetime2 = SYSUTCDATETIME();
    DECLARE @area int;
    DECLARE @nueva_plantilla_id int;

    SELECT TOP 1 @area = id_area
    FROM dbo.AREA
    WHERE UPPER(LTRIM(RTRIM(nombre_area))) IN (N'TIC', N'TI')
    ORDER BY CASE WHEN UPPER(LTRIM(RTRIM(nombre_area))) = N'TIC' THEN 0 ELSE 1 END, id_area;

    IF @area IS NULL
        THROW 51242, 'No existe el área TI/TIC en dbo.AREA. Revisar sin crear duplicados.', 1;

    DECLARE @obsoletas TABLE (Codigo nvarchar(50) PRIMARY KEY);
    INSERT INTO @obsoletas (Codigo)
    VALUES
        (N'cartilla_tic_equipos'),
        (N'cartilla_tic_entregas'),
        (N'cartilla_tic_devoluciones'),
        (N'cartilla_tic_informes_tecnicos'),
        (N'cartilla_tic_ampliaciones'),
        (N'cartilla_tic_trabajadores'),
        (N'cartilla_tic_recursos'),
        (N'cartilla_tic_reportes');

    -- Usuarios activos que hoy tienen al menos una plantilla TIC anterior asignada (más DCULQUI si está activo).
    DECLARE @usuarios_objetivo TABLE (UserId int PRIMARY KEY);
    INSERT INTO @usuarios_objetivo (UserId)
    SELECT DISTINCT u.UserId
    FROM dbo.UserPlantilla u
    INNER JOIN dbo.Plantilla p ON p.PlantillaId = u.PlantillaId
    INNER JOIN @obsoletas o ON o.Codigo = p.Codigo
    INNER JOIN dbo.user_user usr ON usr.id = u.UserId AND usr.active = 1
    WHERE u.Estado = N'Activo' AND u.DeletedAt IS NULL
    UNION
    SELECT usr.id
    FROM dbo.user_user usr
    WHERE usr.username = N'DCULQUI' AND usr.active = 1;

    -- 1. Crear o reactivar la plantilla única Inventario TIC.
    DECLARE @codigo_nuevo nvarchar(50) = N'cartilla_tic_inventario';
    DECLARE @nombre_nuevo nvarchar(150) = N'Inventario TIC';
    DECLARE @desc_nueva nvarchar(400) = N'EQUIPOS, ASIGNACIONES, INFORMES, TRABAJADORES, CONSUMIBLES Y REPORTES TIC';
    DECLARE @payload_nuevo nvarchar(max) = N'{"domain":"tic_asignaciones","flow":"inventario_unificado","transactional":true,"requiresGeo":false}';

    IF EXISTS (SELECT 1 FROM dbo.Plantilla WHERE Codigo = @codigo_nuevo AND Version <> 1)
        THROW 51243, 'Existe una versión distinta de cartilla_tic_inventario. Revisar antes de actualizar.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.Plantilla WITH (UPDLOCK, HOLDLOCK) WHERE Codigo = @codigo_nuevo)
    BEGIN
        INSERT INTO dbo.Plantilla (Codigo, Nombre, Descripcion, PayloadJson, Version, IsActive, UpdatedAt, DeletedAt)
        VALUES (@codigo_nuevo, @nombre_nuevo, @desc_nueva, @payload_nuevo, 1, 1, @ahora, NULL);
    END
    ELSE
    BEGIN
        UPDATE dbo.Plantilla
        SET Nombre = @nombre_nuevo,
            Descripcion = @desc_nueva,
            PayloadJson = @payload_nuevo,
            IsActive = 1,
            DeletedAt = NULL,
            UpdatedAt = @ahora
        WHERE Codigo = @codigo_nuevo;
    END;

    SELECT @nueva_plantilla_id = PlantillaId
    FROM dbo.Plantilla
    WHERE Codigo = @codigo_nuevo;

    -- 2. Vincular al área TI/TIC para que sea asignable en Usuarios App igual que las demás áreas.
    IF NOT EXISTS (SELECT 1 FROM dbo.area_plantilla WHERE id_area = @area AND id_plantilla = @nueva_plantilla_id)
    BEGIN
        INSERT INTO dbo.area_plantilla (id_area, id_plantilla, orden, is_active, created_at, updated_at)
        VALUES (@area, @nueva_plantilla_id, 10, 1, @ahora, @ahora);
    END
    ELSE
    BEGIN
        UPDATE dbo.area_plantilla
        SET orden = 10,
            is_active = 1,
            updated_at = @ahora
        WHERE id_area = @area AND id_plantilla = @nueva_plantilla_id;
    END;

    -- 3. Asignar Inventario TIC a todos los usuarios que tenían alguna plantilla TIC activa (y a DCULQUI).
    UPDATE up
    SET Estado = N'Activo',
        DeletedAt = NULL,
        UpdatedAt = @ahora
    FROM dbo.UserPlantilla up
    INNER JOIN @usuarios_objetivo uo ON uo.UserId = up.UserId
    WHERE up.PlantillaId = @nueva_plantilla_id;

    INSERT INTO dbo.UserPlantilla (UserId, PlantillaId, Estado, AssignedAt, UpdatedAt, DeletedAt)
    SELECT uo.UserId, @nueva_plantilla_id, N'Activo', @ahora, @ahora, NULL
    FROM @usuarios_objetivo uo
    WHERE NOT EXISTS (
        SELECT 1
        FROM dbo.UserPlantilla up WITH (UPDLOCK, HOLDLOCK)
        WHERE up.UserId = uo.UserId AND up.PlantillaId = @nueva_plantilla_id
    );

    -- 4. Desasignar las 8 plantillas anteriores de TODOS los usuarios.
    UPDATE up
    SET Estado = N'Inactivo',
        DeletedAt = @ahora,
        UpdatedAt = @ahora
    FROM dbo.UserPlantilla up
    INNER JOIN dbo.Plantilla p ON p.PlantillaId = up.PlantillaId
    INNER JOIN @obsoletas o ON o.Codigo = p.Codigo
    WHERE up.Estado = N'Activo' OR up.DeletedAt IS NULL;

    -- 5. Quitar las 8 plantillas anteriores de area_plantilla y desactivarlas/marcarlas eliminadas en Plantilla
    --    para impedir que se muestren o puedan volver a asignarse desde Usuarios App.
    UPDATE ap
    SET is_active = 0,
        updated_at = @ahora
    FROM dbo.area_plantilla ap
    INNER JOIN dbo.Plantilla p ON p.PlantillaId = ap.id_plantilla
    INNER JOIN @obsoletas o ON o.Codigo = p.Codigo
    WHERE ap.is_active = 1;

    UPDATE p
    SET IsActive = 0,
        DeletedAt = @ahora,
        UpdatedAt = @ahora
    FROM dbo.Plantilla p
    INNER JOIN @obsoletas o ON o.Codigo = p.Codigo
    WHERE p.IsActive <> 0 OR p.DeletedAt IS NULL;

    COMMIT TRANSACTION;

    -- Verificación final
    SELECT p.PlantillaId, p.Codigo, p.Nombre, p.IsActive, p.DeletedAt, a.nombre_area AS AreaAsignable, ap.is_active AS AreaActiva
    FROM dbo.Plantilla p
    LEFT JOIN dbo.area_plantilla ap ON ap.id_plantilla = p.PlantillaId
    LEFT JOIN dbo.AREA a ON a.id_area = ap.id_area
    WHERE p.Codigo LIKE N'cartilla_tic_%'
    ORDER BY p.IsActive DESC, p.PlantillaId;

    SELECT COUNT(*) AS AsignacionesActivasObsoletasRestantes
    FROM dbo.UserPlantilla up
    INNER JOIN dbo.Plantilla p ON p.PlantillaId = up.PlantillaId
    INNER JOIN @obsoletas o ON o.Codigo = p.Codigo
    WHERE up.Estado = N'Activo' AND up.DeletedAt IS NULL;

    SELECT usr.id, usr.username, p.Codigo, up.Estado
    FROM dbo.UserPlantilla up
    INNER JOIN dbo.user_user usr ON usr.id = up.UserId
    INNER JOIN dbo.Plantilla p ON p.PlantillaId = up.PlantillaId
    WHERE p.Codigo = @codigo_nuevo AND up.Estado = N'Activo' AND up.DeletedAt IS NULL
    ORDER BY usr.username;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
