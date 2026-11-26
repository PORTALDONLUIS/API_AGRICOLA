-- Plantilla TIC unificada: Inventario TIC (cartilla_tic_inventario).
-- Reemplaza las 8 cartillas TIC anteriores. Asignable desde Usuarios App (módulo TI/TIC)
-- igual que las plantillas de las demás áreas.
-- Para migrar una base que aún tiene las 8 cartillas anteriores activas, ejecutar también
-- consolidar_cartilla_tic_inventario.sql (desasigna y bloquea las 8 obsoletas).
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_NAME() <> N'APP_AGRICOLA' THROW 51240, 'Base incorrecta.', 1;
BEGIN TRY
 BEGIN TRANSACTION;
 DECLARE @usuario int,@area int,@ahora datetime2=SYSUTCDATETIME(),@plantilla_id int;
 SELECT @usuario=id FROM dbo.user_user WHERE username=N'DCULQUI' AND active=1;
 IF @usuario IS NULL THROW 51241,'DCULQUI no existe o no está activo.',1;
 SELECT TOP 1 @area=id_area FROM dbo.AREA
  WHERE UPPER(LTRIM(RTRIM(nombre_area))) IN (N'TIC',N'TI')
  ORDER BY CASE WHEN UPPER(LTRIM(RTRIM(nombre_area)))=N'TIC' THEN 0 ELSE 1 END, id_area;
 IF @area IS NULL THROW 51242,'No existe el área TI/TIC. Revisar sin crear duplicados.',1;

 DECLARE @codigo nvarchar(50)=N'cartilla_tic_inventario',
         @nombre nvarchar(150)=N'Inventario TIC',
         @desc nvarchar(400)=N'EQUIPOS, ASIGNACIONES, INFORMES, TRABAJADORES, CONSUMIBLES Y REPORTES TIC',
         @payload nvarchar(max)=N'{"domain":"tic_asignaciones","flow":"inventario_unificado","transactional":true,"requiresGeo":false}';

 IF EXISTS(SELECT 1 FROM dbo.Plantilla WHERE Codigo=@codigo AND Version<>1)
  THROW 51243,'Existe una versión distinta de cartilla_tic_inventario. Revisar antes de actualizar.',1;

 IF NOT EXISTS(SELECT 1 FROM dbo.Plantilla WITH(UPDLOCK,HOLDLOCK) WHERE Codigo=@codigo)
  INSERT dbo.Plantilla(Codigo,Nombre,Descripcion,PayloadJson,Version,IsActive,UpdatedAt,DeletedAt)
  VALUES(@codigo,@nombre,@desc,@payload,1,1,@ahora,NULL);
 ELSE
  UPDATE dbo.Plantilla SET Nombre=@nombre,Descripcion=@desc,PayloadJson=@payload,IsActive=1,DeletedAt=NULL,UpdatedAt=@ahora
  WHERE Codigo=@codigo;

 SELECT @plantilla_id=PlantillaId FROM dbo.Plantilla WHERE Codigo=@codigo;

 IF NOT EXISTS(SELECT 1 FROM dbo.area_plantilla WHERE id_area=@area AND id_plantilla=@plantilla_id)
  INSERT dbo.area_plantilla(id_area,id_plantilla,orden,is_active,created_at,updated_at)
  VALUES(@area,@plantilla_id,10,1,@ahora,@ahora);
 ELSE
  UPDATE dbo.area_plantilla SET orden=10,is_active=1,updated_at=@ahora WHERE id_area=@area AND id_plantilla=@plantilla_id;

 IF NOT EXISTS(SELECT 1 FROM dbo.UserPlantilla WITH(UPDLOCK,HOLDLOCK) WHERE UserId=@usuario AND PlantillaId=@plantilla_id)
  INSERT dbo.UserPlantilla(UserId,PlantillaId,Estado,AssignedAt,UpdatedAt,DeletedAt)
  VALUES(@usuario,@plantilla_id,N'Activo',@ahora,@ahora,NULL);
 ELSE
  UPDATE dbo.UserPlantilla SET Estado=N'Activo',DeletedAt=NULL,UpdatedAt=@ahora WHERE UserId=@usuario AND PlantillaId=@plantilla_id;

 COMMIT TRANSACTION;
 SELECT PlantillaId,Codigo,Nombre,IsActive FROM dbo.Plantilla WHERE PlantillaId=@plantilla_id;
END TRY
BEGIN CATCH
 IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
 THROW;
END CATCH;
