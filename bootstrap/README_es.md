# bootstrap/

[English](README.md)

Este módulo resuelve el problema del huevo y la gallina: el pipeline necesita una identidad, roles y un sitio donde guardar su estado antes de poder desplegar nada, y no puede crearlos él mismo. Por eso los creo aquí, y este módulo lo aplico desde mi Mac.

## Qué crea

| Recurso | Nombre | Por qué |
|---|---|---|
| Resource group | `rg-tfstate` | Guarda el almacenamiento del estado y la identidad del pipeline, aparte de `rg-lab-dev` para que un teardown no los toque |
| Resource group | `rg-lab-dev` | Donde despliega el pipeline. Se crea aquí porque el pipeline no tiene permisos en la suscripción |
| Cuenta de almacenamiento | `stlabtfstate050201` | Guarda el estado de `infra/`. Solo Entra ID (claves compartidas desactivadas), con versionado y soft delete de 7 días |
| Contenedor de blobs | `tfstate` | Contenedor privado para el archivo de estado. El único sitio donde el pipeline puede leer y escribir blobs |
| Identidad administrada | `id-pipeline` | El pipeline inicia sesión con esta identidad (OIDC). Está en `rg-tfstate` para que el pipeline no pueda cambiarla |
| Identidad administrada | `id-web` | Las VM la usan para descargar el certificado TLS de Key Vault |
| Identidad administrada | `id-logic` | La Logic App la usa para leer el webhook de Slack de Key Vault |
| Credencial federada | `fic-sc-azure-lab-dev` | Hace que `id-pipeline` confíe solo en el service connection `sc-azure-lab-dev` |
| Clave pública SSH | `lab-dev-key` | La parte pública de mi clave breakglass. `infra/` la lee para crear las VM |
| Management lock | `lock-rg-tfstate` | Impide que alguien elimine `rg-tfstate` y sus recursos |

Estos son todos los roles del proyecto. El pipeline no puede conceder ninguno ([ADR-004](../docs/ADR_es/ADR-004.md)).

| Quién | Rol | Dónde |
|---|---|---|
| `id-pipeline` | Contributor | `rg-lab-dev` |
| `id-pipeline` | Storage Blob Data Contributor | el contenedor `tfstate` |
| `id-pipeline` | Key Vault Certificates Officer | `rg-lab-dev` |
| `id-web` | Key Vault Secrets User | `rg-lab-dev` |
| `id-logic` | Key Vault Secrets User | `rg-lab-dev` |
| Mi cuenta | Virtual Machine Administrator Login | `rg-lab-dev` |

## Por qué lo aplico desde mi Mac

- **El almacenamiento del estado todavía no existe:** la primera vez que lo aplico no hay dónde guardar su estado, así que se queda en local ([ADR-002](../docs/ADR_es/ADR-002.md)).
- **Necesita muchos permisos:** para crear resource groups hacen falta permisos en la suscripción, y para conceder roles hace falta un rol como Owner. Mi cuenta los tiene.
- **El pipeline no debería tenerlos:** con esos permisos podría concederse roles a sí mismo.

## El orden que tuve que seguir

Dentro de este módulo hay un segundo problema del huevo y la gallina. La credencial federada necesita dos valores, el emisor y el sujeto, y Azure DevOps solo los genera cuando creo el service connection. Pero el service connection necesita el client ID de `id-pipeline`, que no existe hasta que Terraform la crea. Lo resolví en cuatro pasos:

1. **Primer apply:** creó los resource groups, el almacenamiento del estado e `id-pipeline` con sus roles.
2. **Service connection en borrador:** lo creé a mano en Azure DevOps con ese client ID, y Azure DevOps me dio el emisor y el sujeto.
3. **Segundo apply:** creó la credencial federada con esos dos valores.
4. **Verificar:** Azure DevOps consiguió un token y Entra ID lo aceptó. Esto solo demuestra que el inicio de sesión funciona. Los roles se probaron con la primera ejecución del pipeline.

El emisor y el sujeto contienen los ID de mi tenant y de mi organización, por eso están en `terraform.tfvars`, que está en `.gitignore`.

## Cómo está protegido el estado

Si se pierde el estado de `infra/`, Terraform se olvida de lo que desplegó. Cada capa protege de algo distinto:

- **`prevent_destroy`:** Terraform se niega a eliminar la cuenta de almacenamiento y el contenedor.
- **El lock:** Azure también se niega a eliminar la cuenta de almacenamiento, aunque alguien lo intente desde el portal. Un Owner tendría que quitar antes el lock.
- **Versionado y soft delete:** el lock no protege lo que hay dentro de la cuenta. Si se sobrescribe el estado puedo volver a una versión anterior, y si se elimina el archivo o el contenedor puedo recuperarlo durante 7 días.

## Resource providers

Azure exige que cada servicio esté registrado en la suscripción antes de poder usarlo. Normalmente lo hace Terraform, pero para eso hacen falta permisos en la suscripción y el pipeline no tiene ninguno. Por eso lo desactivé en `infra/` y registré los 11 providers con mi propia cuenta, usando el script `register-providers.sh`.

## Contrapartidas

Lo que pierdo con estas decisiones está en [ADR-002](../docs/ADR_es/ADR-002.md) (estado local), [ADR-003](../docs/ADR_es/ADR-003.md) (almacenamiento del estado abierto a internet) y [ADR-004](../docs/ADR_es/ADR-004.md) (roles sobre el resource group).
