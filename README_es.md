# Azure Secure Infrastructure

[English](README.md)

Infraestructura de Azure desplegada con Terraform desde un pipeline de Azure DevOps. El pipeline se autentica en Azure con federación de identidades (OIDC) y los workloads usan identidades administradas. El pipeline despliega `infra/`: dos VM web en zonas de disponibilidad distintas detrás de un Load Balancer con redundancia de zona, certificados TLS desde Key Vault, acceso de administración solo a través de Azure Bastion y alertas con Azure Monitor. Hice este proyecto para practicar patrones de entornos empresariales: mínimo privilegio, ninguna credencial en el código ni en el pipeline y observabilidad.

**Tecnologías:** Azure (VM, Load Balancer, Bastion, Key Vault, Monitor, Logic Apps) · Terraform · Azure DevOps (Repos, Pipelines) · Microsoft Entra ID · Checkov · TFLint

[![Arquitectura](docs/images/architecture-v2.png)](docs/images/architecture-v2.svg)

## Puntos clave

- **Sin secretos almacenados:** el pipeline inicia sesión en Azure con un token de corta duración (OIDC), así que no hay ninguna contraseña ni clave que se pueda filtrar o que haya que rotar.
- **El pipeline no puede conceder roles:** solo puedo hacerlo yo, desde `bootstrap/`.
- **Renovación automática del certificado:** Key Vault está configurado para renovar el certificado TLS automáticamente, y las VM están configuradas para coger el nuevo sin volver a desplegar nada.
- **Sin SSH público:** las VM no tienen IP pública, y el acceso de administrador pasa solo por Azure Bastion, iniciando sesión con Microsoft Entra ID y con una clave SSH breakglass como alternativa.
- **Dos zonas de disponibilidad:** dos VM en zonas distintas detrás de un Load Balancer con redundancia de zona, que reciben los parches en días distintos para que una pueda seguir dando servicio mientras se actualiza la otra.

## Estructura del repositorio

```
.
├── bootstrap/                  # Se aplica en local (ADR-002): estado, resource groups, identidades, RBAC
│   ├── main.tf
│   ├── register-providers.sh   # Registra los resource providers que necesita infra/
│   └── README_es.md            # Qué crea y por qué se aplica en local
├── infra/                      # Solo lo despliega el pipeline
│   ├── networking.tf           # VNet, subred de la aplicación, reglas NSG
│   ├── bastion.tf              # Azure Bastion y su NSG
│   ├── loadbalancer.tf         # Standard Load Balancer, health probe, regla de salida
│   ├── compute.tf              # VM web (zonas 1 y 3) y sus extensiones
│   ├── cloud-init/web.yaml     # nginx con el certificado TLS de Key Vault
│   ├── keyvault.tf             # Key Vault (RBAC) y certificado TLS
│   ├── monitoring.tf           # Log Analytics, AMA + DCR, alertas, action group
│   ├── logicapp.tf             # Logic App que publica las alertas en Slack
│   ├── maintenance.tf          # Parches de las VM en días distintos (Update Manager)
│   └── budget.tf               # Alertas de presupuesto del resource group
├── pipelines/
│   ├── azure-pipelines.yml     # Validate → Plan → Apply (aprobación manual)
│   └── templates/              # Instalación de Terraform, TFLint, Checkov, login de az CLI con OIDC
└── docs/
    ├── ADR_en/ · ADR_es/       # Registros de decisiones de arquitectura (EN / ES)
    ├── architecture-v2.drawio
    └── images/                 # Diagrama y capturas de las pruebas
```

## Bootstrap

Antes de diseñar e implementar el pipeline tuve que crear la base que necesita para funcionar (el problema del huevo y la gallina), por eso existe `bootstrap/`. Crea la cuenta de almacenamiento donde vive el tfstate de `infra/`, las identidades administradas `id-pipeline`, `id-web` e `id-logic`, la credencial federada y las asignaciones de roles de las tres identidades y de mi cuenta.
Para una explicación más detallada, consulta el [README de bootstrap](bootstrap/README_es.md). Para las decisiones que hay detrás, consulta [ADR-001](docs/ADR_es/ADR-001.md) (identidad del pipeline), [ADR-002](docs/ADR_es/ADR-002.md) (local state) y [ADR-004](docs/ADR_es/ADR-004.md) (asignaciones de roles).

## Pipeline

El pipeline se ejecuta con cada push a `main` que cambie `infra/**` o `pipelines/**`. Tiene tres etapas: Validate → Plan → Apply.

| Etapa | Qué hace | Por qué |
|---|---|---|
| Validate | `terraform fmt`, `init` + `validate`, TFLint y Checkov | Detecta problemas de formato, sintaxis, buenas prácticas y seguridad antes de tocar nada en Azure |
| Plan | Se autentica en Azure, lee el estado remoto, ejecuta `terraform plan` y guarda el plan como artefacto | Compara el código con el estado y con los recursos reales para encontrar cambios nuevos y drift. Si no hay cambios, se salta el Apply |
| Apply | Espera la aprobación manual y después aplica el plan guardado. Solo se ejecuta en `main` y cuando el Plan ha encontrado cambios | Reviso la salida del plan en los logs de la etapa Plan antes de aprobar. Aplicar el archivo guardado significa que se aplica exactamente lo que he aprobado. Si el estado ha cambiado entre medias, Terraform rechaza el plan por estar obsoleto |

La etapa Validate ejecuta dos escáneres que comprueban cosas distintas:

- **TFLint** es un linter para código de Terraform. Ejecuta las reglas de Terraform que trae de serie y además el [ruleset de azurerm](https://github.com/terraform-linters/tflint-ruleset-azurerm) (v0.33.0), que añade comprobaciones específicas de Azure. Cuando lo activé, avisó de que el Key Vault y su certificado no tenían `prevent_destroy`, así que tuve que añadirlo.
- **Checkov** es un escáner de seguridad estático. Compara el código con políticas integradas para encontrar errores de configuración habituales, como un NSG abierto a todo internet o un recurso con acceso de red público. Tres de sus checks están omitidos a propósito en `infra/keyvault.tf`, y cada uno apunta a [ADR-005](docs/ADR_es/ADR-005.md).

La aprobación manual es un check del environment `lab-dev` en Azure DevOps, no está en el YAML. Terraform, TFLint, el ruleset de azurerm y Checkov están fijados a versiones concretas.

![Pipeline esperando la aprobación manual](docs/images/02-pipeline-approval-pending.png)

## Identidad y RBAC

Cada parte que necesita acceder a Azure usa una identidad administrada, solo con los roles que necesita. Todos los roles los concedo yo desde `bootstrap/` ([ADR-004](docs/ADR_es/ADR-004.md)).

| Identidad | Quién la usa | Rol | Dónde |
|---|---|---|---|
| `id-pipeline` | El pipeline (se autentica con OIDC) | Contributor | `rg-lab-dev` |
| `id-pipeline` | El pipeline, para leer y escribir el estado de Terraform | Storage Blob Data Contributor | el contenedor `tfstate` |
| `id-pipeline` | El pipeline, para crear el certificado TLS en Key Vault | Key Vault Certificates Officer | `rg-lab-dev` |
| `id-web` | Las dos VM: para descargar el certificado TLS y para enviar logs y métricas a Log Analytics | Key Vault Secrets User | `rg-lab-dev` |
| `id-logic` | La Logic App, para leer la URL del webhook de Slack | Key Vault Secrets User | `rg-lab-dev` |
| La identidad propia de cada VM | La extensión de inicio de sesión de Microsoft Entra ID | ninguno | — |
| Mi cuenta de usuario | Iniciar sesión en las VM | Virtual Machine Administrator Login | `rg-lab-dev` |

Las VM usan `id-web` en lugar de su propia identidad porque la identidad propia de una VM solo existe cuando el pipeline ya ha creado la VM, y entonces el pipeline tendría que darle un rol, cosa que no puede hacer. `id-web` se crea antes en `bootstrap/`, recibe ahí su rol y las VM solo tienen que usarla. Aun así, cada VM tiene activada su propia identidad, sin ningún rol, porque la extensión de inicio de sesión de Entra ID no se instala sin ella.

### Acceso a las máquinas virtuales

Las VM no tienen IP pública y solo aceptan SSH desde Bastion. Me conecto desde el portal de Azure a través de Bastion e inicio sesión con mi cuenta de Entra ID. Mi rol me permite usar sudo, y no necesito ninguna clave SSH.

Azure no crea una VM Linux sin una cuenta de administrador local, así que a `admin-alex` le puse una clave SSH en lugar de una contraseña, y el inicio de sesión con contraseña está desactivado. Esa clave es mi breakglass: si algún día falla el inicio de sesión con Entra ID en las VM, puedo seguir entrando con ella a través de Bastion. La clave privada solo existe en mi Mac.

## Compute

### Las VM

| Nombre | Zona | Tamaño | Imagen | Disco del SO |
|---|---|---|---|---|
| `vm-web-01` | 1 | `Standard_B2ls_v2` | Ubuntu 24.04 LTS | StandardSSD_LRS |
| `vm-web-02` | 3 | `Standard_B2ls_v2` | Ubuntu 24.04 LTS | StandardSSD_LRS |

Usé las zonas 1 y 3 porque mi suscripción solo permitía esas zonas en Spain Central.

### Load Balancer

Un Standard Load Balancer con una IP pública con redundancia de zona (zonas 1, 2 y 3) envía el tráfico HTTPS del puerto 443 a las dos VM, y un health probe HTTPS saca a una VM de la rotación si deja de responder. Su regla de salida está explicada en [Red y seguridad](#red-y-seguridad).

Lo probé parando `vm-web-01`: `vm-web-02` respondió a las seis peticiones.

![La web sigue funcionando con vm-web-01 parada](docs/images/04-lb-failover-web01-down.png)

### Servidor web

cloud-init instala nginx en cada VM. nginx sirve la web en el puerto 443 con el certificado TLS autofirmado de Key Vault.

Las VM están configuradas para coger por su cuenta el certificado nuevo cuando Key Vault lo renueva. Cada hora, la extensión de Key Vault comprueba si hay una versión nueva y la guarda en una carpeta de la VM. Un pequeño watcher (una unidad path de systemd) está pendiente de esa carpeta: cuando algo cambia, primero comprueba que la configuración de nginx sigue siendo válida, y solo entonces le dice a nginx que recargue con el certificado nuevo.

### Extensiones

| Extensión | Para qué sirve |
|---|---|
| AADSSHLoginForLinux | Iniciar sesión con Entra ID en la VM |
| KeyVaultForLinux | Sincronizar el certificado TLS desde Key Vault |
| AzureMonitorLinuxAgent | Monitorizar la VM y enviar sus logs y métricas a Log Analytics |

Checkov, el escáner de seguridad del [Pipeline](#pipeline), tiene una regla que avisa de cualquier extensión en una VM, porque cada extensión es software de más en la máquina, y cuanto menos software, menos sitios por donde atacar. Omito esa regla en las VM a propósito: las tres extensiones hacen falta. Sin ellas no habría inicio de sesión con Entra ID, ni sincronización del certificado, ni monitorización. El motivo está escrito junto al skip en `compute.tf`.

## Red y seguridad

### Red

| Nombre | Rango de direcciones | Para qué sirve |
|---|---|---|
| `vnet-lab` | 10.10.0.0/16 | Red virtual con dos subredes, está dentro de `rg-lab-dev` |
| `snet-app` | 10.10.1.0/24 | La subred de `vm-web-01` y `vm-web-02` |
| `AzureBastionSubnet` | 10.10.2.0/26 | Subred especial que Bastion necesita para desplegarse, tiene que ser /26 o más grande |

### Qué es accesible desde internet

| IP pública | Asociada a | Puerto | Para qué sirve |
|---|---|---|---|
| `pip-lb-lab-dev` | Load Balancer | 443 | Tráfico HTTPS hacia la web en las dos VM |
| `pip-bas-lab-dev` | Bastion | 443 | La exige el SKU Basic de Bastion. Me conecto a ella desde el portal de Azure, y Bastion abre la sesión SSH contra las IP privadas de las VM, así que el SSH de las VM nunca queda expuesto |

### Reglas NSG

| NSG | Regla | Desde | Hacia | Puerto | Por qué |
|---|---|---|---|---|---|
| `nsg-app` | Allow-HTTPS-Inbound | Internet | `snet-app` | 443 | Permite que el tráfico web llegue a las VM |
| `nsg-app` | Allow-SSH-From-Bastion | `AzureBastionSubnet` | `snet-app` | 22 | Bastion la necesita para poder acceder a las VM |
| `nsg-app` | Deny-SSH-From-Vnet | VirtualNetwork | `snet-app` | 22 | Por defecto, Azure permite todo el tráfico dentro de la VNet. Sin esta regla, cada VM podría entrar por SSH en la otra |

`nsg-bastion` tiene las 8 reglas que Microsoft exige en `AzureBastionSubnet` ([Configurar reglas NSG para Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-nsg)). Están definidas una sola vez en un mapa de `locals` y las crea un único recurso con `for_each`.

| Regla | Dirección | Desde | Hacia | Puerto | Por qué |
|---|---|---|---|---|---|
| AllowHttpsInbound | Entrada | Internet | * | 443 | Mi sesión del navegador con Bastion |
| AllowGatewayManagerInbound | Entrada | GatewayManager | * | 443 | Permite que Azure gestione el host de Bastion |
| AllowBastionHostCommunication | Entrada | VirtualNetwork | VirtualNetwork | 8080, 5701 | Los componentes internos de Bastion hablan entre ellos |
| AllowAzureLoadBalancerInbound | Entrada | AzureLoadBalancer | * | 443 | Health probes |
| AllowSshRdpOutbound | Salida | * | VirtualNetwork | 22, 3389 | Bastion abre la sesión SSH con las VM |
| AllowAzureCloudOutbound | Salida | * | AzureCloud | 443 | Envía a Azure los logs de diagnóstico y de medición de Bastion |
| AllowBastionCommunication | Salida | VirtualNetwork | VirtualNetwork | 8080, 5701 | Los componentes internos de Bastion hablan entre ellos |
| AllowHttpOutbound | Salida | * | Internet | 80 | Validación de sesiones y certificados |

### Tráfico de salida

Las VM no tienen IP pública y las dos subredes tienen desactivado el acceso de salida por defecto, así que su única forma de salir a internet es la regla de salida del Load Balancer, que usa su IP pública. Microsoft recomienda este tipo de salida explícita en lugar de la salida automática que da Azure por defecto ([Acceso de salida predeterminado en Azure](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)).

apt y los parches, la extensión de inicio de sesión de Entra ID, la sincronización del certificado de Key Vault y el agente de Azure Monitor salen por ahí. El tráfico no se filtra por destino: `nsg-app` no tiene reglas de salida, y para filtrar por dominio haría falta Azure Firewall.

### Key Vault

| Elemento | Cómo llegó ahí | Quién lo lee | Renovación |
|---|---|---|---|
| `certificate-web` | Recurso de Terraform, creado por el pipeline | Las dos VM (`id-web`) | Configurado para renovarse automáticamente 30 días antes de caducar (dura 12 meses) |
| `slack-webhook-url` | Añadido a mano con un rol temporal que me quité después (acceso just-in-time manual) | La Logic App (`id-logic`) | Ninguna, se cambia a mano |

Cómo está protegido el Key Vault:

- **Acceso solo con roles de Azure:** el Key Vault usa el modelo de permisos RBAC, así que nadie puede leer directamente el certificado ni el webhook sin un rol de datos de Key Vault, ni siquiera un Owner o un Contributor. Quién tiene cada rol está en [Identidad y RBAC](#identidad-y-rbac). Con el modelo antiguo de access policies, el pipeline, como Contributor, podría haberse dado acceso a sí mismo ([ADR-004](docs/ADR_es/ADR-004.md)).
- **No se pierde nada por accidente:** con soft delete, un Key Vault, un certificado o un secreto eliminado se puede recuperar durante 7 días, y purge protection impide que nadie, ni siquiera un Owner, lo elimine del todo antes de que pasen esos 7 días.
- **Cada acceso queda registrado:** el Key Vault envía sus logs de auditoría (AuditEvent) a Log Analytics, así que puedo ver quién ha leído o cambiado qué, y cuándo.
- **El acceso público está activado:** el pipeline se ejecuta en agentes hospedados por Microsoft, que solo llegan a endpoints públicos. Entra ID y RBAC deciden quién entra ([ADR-005](docs/ADR_es/ADR-005.md)).

Así se ve en Log Analytics un intento denegado de listar los certificados:

![Acceso denegado al Key Vault en el registro de auditoría](docs/images/09-keyvault-audit-403.png)

## Monitorización

La monitorización me dice si la web funciona y quién ha accedido a qué. Si se cae una VM, la otra sigue sirviendo la web: es un servicio degradado (Sev 2). Si se caen las dos, la web está completamente caída (Sev 0).

### Qué se recoge

Todo va a un único workspace de Log Analytics, `law-lab-dev`, y se guarda durante 30 días.

| Origen | Qué registra | A qué ayuda a responder | Quién lo envía |
|---|---|---|---|
| `vm-web-01` y `vm-web-02` | Inicios de sesión y uso de sudo | ¿Quién entró y quién usó permisos de administrador? | Azure Monitor Agent |
| `vm-web-01` y `vm-web-02` | Avisos y errores del sistema | ¿Qué falló en la VM? | Azure Monitor Agent |
| `vm-web-01` y `vm-web-02` | CPU, memoria, disco y carga, cada 60 segundos | ¿Estaba sobrecargada la VM? | Azure Monitor Agent |
| Key Vault | Todos los accesos, además de sus métricas | ¿Quién leyó o cambió un secreto? | Diagnostic setting |

### Alertas

| Alerta | Cuándo salta | Qué significa | Severidad |
|---|---|---|---|
| `alert-lb-probe-lab-dev` | Una VM responde a menos del 95 % de sus comprobaciones de estado durante 5 minutos | Esa VM está caída o fallando, la otra sigue sirviendo la web | Sev 2 |
| `alert-lb-datapath-lab-dev` | El Load Balancer no puede entregar tráfico durante 5 minutos | La web está completamente caída | Sev 0 |
| `alert-lb-health-lab-dev` | Azure indica que el Load Balancer está degradado o no disponible | El Load Balancer tiene un problema, causado por Azure o por mi propia configuración | Sin definir |
| `alert-rbac-write-lab-dev` | Se crea o se cambia una asignación de rol en `rg-lab-dev` | Alguien ha recibido acceso. Los roles permanentes solo salen de `bootstrap/`, así que investigo cualquier cosa que no reconozca | Sev 4 |

Probé las dos primeras parando nginx, que para el Load Balancer es lo mismo que una VM caída: nadie responde a sus comprobaciones de estado. Primero lo paré en una VM y saltó la alerta Sev 2. Después lo paré también en la otra: volvió a saltar la Sev 2 y, a continuación, la Sev 0. Todas volvieron a "Resolved" cuando nginx estaba funcionando de nuevo. También probé la de asignación de roles: saltó el 15 de diciembre, cuando concedí un rol.

![Alertas activadas](docs/images/11-alerts-fired.png)

![Alertas resueltas](docs/images/13-alerts-resolved.png)

![Alerta de asignación de roles activada](docs/images/17-alert-rbac-fired.png)

### Cómo me llega una alerta

Cada alerta está configurada para llegar a mi correo y a un canal de Slack a la vez, así que si uno falla todavía me queda el otro.

El correo llega directamente desde Azure Monitor. Slack pasa por una Logic App, que convierte la alerta en un mensaje corto. Para publicarlo, la Logic App lee la URL del webhook de Slack desde Key Vault como `id-logic`. Cualquiera que tenga esa URL puede publicar en el canal, por eso la trato como un secreto.

![Alerta en Slack](docs/images/16-slack-alert.png)

También puedo ver las alertas de los últimos 30 días en el portal de Azure.

### Qué no está cubierto

Los logs de nginx no se recogen, y ninguna alerta usa los datos de las VM: están ahí para investigar cuando ya ha pasado algo. Las alertas de presupuesto están en [Operaciones](#operaciones).

## Operaciones

### Actualizaciones

Las VM están configuradas para actualizarse de noche: `vm-web-01` el sábado y `vm-web-02` el domingo, las dos a la 01:00 (hora de Madrid). Las puse en días distintos para que una pueda seguir sirviendo la web mientras la otra se actualiza.

Solo instalo actualizaciones críticas y de seguridad, y una VM solo se reinicia si la actualización lo necesita.

### Presupuesto

Puse un presupuesto mensual en `rg-lab-dev` para no llevarme una sorpresa con la factura. Configuré alertas por correo y Slack para cuando haya gastado el 80 %, cuando lo haya gastado todo y cuando Azure calcule que lo voy a gastar todo antes de que acabe el mes.

Solo me avisa, no hay stop loss: si me paso del presupuesto, todo sigue funcionando y yo sigo pagando.

## Decisiones

Dejé por escrito las decisiones importantes de este proyecto como ADR (registros de decisiones de arquitectura). Cada uno explica qué elegí, qué otras opciones tenía y por qué las descarté. Están todos en [docs/ADR_es](docs/ADR_es/README.md).

- **El pipeline no usa contraseña:** se autentica con OIDC y una identidad administrada, así que no hay ningún secreto que se pueda filtrar o que caduque ([ADR-001](docs/ADR_es/ADR-001.md)).
- **El estado de bootstrap se queda en mi Mac:** ese archivo tiene datos sensibles en texto plano, así que lo guardo donde el pipeline no puede llegar ([ADR-002](docs/ADR_es/ADR-002.md)).
- **El almacenamiento del estado está abierto a internet, pero no a todo el mundo:** el pipeline se ejecuta en máquinas de Microsoft, fuera de mi red, así que tiene que llegar desde ahí. Entra ID y los roles deciden quién entra ([ADR-003](docs/ADR_es/ADR-003.md)).
- **El pipeline no puede conceder roles:** si pudiera, cualquiera que entrara en él podría darse más acceso. Todos los roles los concedo yo desde `bootstrap/` ([ADR-004](docs/ADR_es/ADR-004.md)).
- **El Key Vault también está abierto a internet:** es el mismo motivo y la misma protección que en el almacenamiento del estado ([ADR-005](docs/ADR_es/ADR-005.md)).
- **Entro en las VM con mi cuenta de Entra ID, no con una clave SSH:** por eso pago Bastion Basic en lugar de usar el gratuito. La clave SSH es solo para emergencias ([ADR-006](docs/ADR_es/ADR-006.md)).

## Problemas conocidos

- **Certificado autofirmado:** el propio Key Vault emite el certificado TLS, así que los navegadores muestran un aviso al abrir la web. Una web real usaría un certificado de una autoridad de certificación de confianza.
- **Los roles de Key Vault cubren todo el resource group:** el Key Vault todavía no existe cuando se ejecuta `bootstrap/`, así que los roles se conceden sobre `rg-lab-dev`. Como consecuencia, `id-web` también puede leer el webhook de Slack e `id-logic` puede leer el certificado. Es aceptable con un solo Key Vault ([ADR-004](docs/ADR_es/ADR-004.md)).
- **Mi cuenta de Owner puede saltarse los límites:** sin un rol de datos, Owner no puede leer el Key Vault ni el almacenamiento del estado. Podría concederse uno, pero eso queda en el registro de actividad, y en `rg-lab-dev` también hay configurada una alerta que avisa por Slack. En las VM, el rol Owner por sí solo no permite iniciar sesión con Entra ID, pero puede restablecer la clave SSH del administrador o ejecutar comandos como root mediante extensiones de la VM.
- **La alerta de asignación de roles solo vigila `rg-lab-dev`:** una asignación de rol nueva en `rg-tfstate`, donde están el estado e `id-pipeline`, no enviaría ninguna alerta.

## Mejoras futuras

- **Segunda región:** desplegar la capa web en dos regiones, manteniendo las zonas en cada una, detrás de un load balancer global (Azure global Load Balancer o Front Door).
- **Entornos dev y prod:** un único pipeline multi-stage que despliegue los dos, con una aprobación antes de prod.
- **Validación de pull requests:** ejecutar plan, TFLint y Checkov en cada pull request antes de poder hacer merge.
- **Agentes privados:** un Managed DevOps Pool con inyección en la VNet, para que los agentes se ejecuten dentro de mi VNet y el almacenamiento del estado y el Key Vault puedan desactivar el acceso público (private endpoints).
- **Cuentas de acceso de emergencia:** dos cuentas breakglass de Entra ID con llaves FIDO2, excluidas de Conditional Access y con una alerta en cada inicio de sesión.
- **Identidades separadas para plan y apply:** una identidad de solo lectura para el plan, para que un pull request por sí solo nunca pueda cambiar nada.
- **Un Key Vault por aplicación:** el certificado TLS y el webhook de Slack en Key Vaults separados, con los roles concedidos sobre cada uno, para que `id-web` e `id-logic` solo lleguen a su propio secreto.
- **Alerta de roles en toda la suscripción:** vigilar las asignaciones de roles nuevas en toda la suscripción, no solo en `rg-lab-dev`, creada desde `bootstrap/` porque el pipeline no tiene permisos a ese nivel.
