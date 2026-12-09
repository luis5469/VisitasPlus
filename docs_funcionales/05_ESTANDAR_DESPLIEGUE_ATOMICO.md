# Estándar de Despliegue Atómico — VisitaPDV (Rocky Linux 9)

Este documento registra la adaptación del **Estándar Genérico de Despliegue Atómico tipo Nemyvo** a la arquitectura real de **VisitaPDV** (`.NET 10`, PostgreSQL, `systemd` y Nginx en Rocky Linux 9).

---

## 1. Arquitectura real en producción

| Componente | Detalle verificado |
| :--- | :--- |
| **Directorio base** | `/var/www/visitapdv` |
| **Repositorio Git (solo fetch)** | `/var/www/visitapdv/repo` |
| **Enlace activo (atómico)** | `/var/www/visitapdv/current -> /var/www/visitapdv/releases/<RELEASE_ID>` |
| **Backend API (`.NET 10`)** | `visitapdv-api.service` → `http://127.0.0.1:5284` (`GET /health`) |
| **Admin Portal (Blazor Server `.NET 10`)** | `visitapdv-admin.service` → `http://127.0.0.1:5050` (`GET /login`) |
| **Configuración fuera de Git** | `/var/www/visitapdv/shared/appsettings.Production.json` (permisos `600`, enlazado en `api/`) |
| **Configuración de Admin** | Inyectada por `systemd` (`ApiBaseUrl=http://127.0.0.1:5284`, `ASPNETCORE_ENVIRONMENT=Production`); opcionalmente enlaza `shared/appsettings.Admin.Production.json` si existe |
| **Logs persistentes de aplicación** | `/var/www/visitapdv/shared/logs/api` (enlazado en `api/logs`) |
| **Almacenamiento multimedia** | Azure Blob Storage (`AzureBlobService`); no requiere `shared/uploads` |
| **Bitácoras de despliegue** | `/var/www/visitapdv/logs/deploy_<timestamp>.log` (sin secretos) |

---

## 2. Instalación inicial del script en Rocky Linux

Una vez que `scripts/deploy.sh` esté en GitHub, actualiza `/var/www/visitapdv/repo` y enlaza/copia el script en la raíz de `/var/www/visitapdv`:

```bash
cd /var/www/visitapdv/repo
git pull origin main
chmod +x /var/www/visitapdv/repo/scripts/deploy.sh
ln -sfn /var/www/visitapdv/repo/scripts/deploy.sh /var/www/visitapdv/deploy.sh
mkdir -p /var/www/visitapdv/logs /var/www/visitapdv/shared/logs/api
```

---

## 3. Operación cotidiana

### Consultar estado actual
```bash
/var/www/visitapdv/deploy.sh status
```

### Desplegar un commit, tag o rama explícita
```bash
# Por commit exacto (recomendado por el estándar)
/var/www/visitapdv/deploy.sh deploy 11356ea

# Por tag
/var/www/visitapdv/deploy.sh deploy v1.1.0

# Por rama remota (el script resuelve e inmoviliza el SHA completo antes de compilar)
/var/www/visitapdv/deploy.sh deploy origin/main
```

### Ejecutar rollback de código
```bash
# Volver automáticamente a la release inmediatamente anterior
/var/www/visitapdv/deploy.sh rollback

# Volver a una release específica (ejemplo: v1.0.0)
/var/www/visitapdv/deploy.sh rollback v1.0.0
```

> **Importante:** Un rollback de código **no revierte** cambios en la base de datos PostgreSQL.

---

## 4. Garantías implementadas en `scripts/deploy.sh`

1. **Sin despliegues concurrentes:** usa `flock` sobre `/var/www/visitapdv/.deploy.lock`.
2. **Build aislado:** exporta el commit resuelto con `git archive` a un directorio temporal y publica con `dotnet publish -c Release` dentro de `releases/<YYYYMMDD_HHMMSS>_<SHORT_SHA>/{api,admin}`. Nunca compila sobre `current`.
3. **Intercambio atómico:** crea `current_tmp`, valida `api/` y `admin/` y sustituye `current` con `mv -Tf`.
4. **Health checks y rollback automático:** tras reiniciar `visitapdv-api` y `visitapdv-admin`, verifica estado `systemd` y HTTP `200` en `http://127.0.0.1:5284/health` y `http://127.0.0.1:5050/login`. Si alguno falla, restaura automáticamente la release previa.
5. **Base de datos segura:** detecta y avisa si hubo cambios en `scripts/*.sql` entre la release previa y la nueva, pero nunca ejecuta SQL automáticamente sin backup (`pg_dump`) y aprobación explícita.
6. **Retención segura:** conserva las últimas `5` releases (`--keep N`) y nunca elimina la release activa ni la inmediatamente anterior.
