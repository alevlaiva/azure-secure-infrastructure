# Registros de decisiones de arquitectura (ADR)

[English](../ADR_en/README.md)

Estas son las decisiones importantes de este proyecto. En cada una explico qué necesitaba, qué opciones tenía, cuál elegí y a qué renuncio con ella. Los README solo las resumen.

| ADR | Título | Estado | Fecha |
|-----|--------|--------|-------|
| [001](ADR-001.md) | Autenticar el pipeline con OIDC como identidad administrada asignada por el usuario | Aceptada | 2026-12-02 |
| [002](ADR-002.md) | Mantener local el estado de bootstrap/ | Aceptada | 2026-12-04 |
| [003](ADR-003.md) | Mantener el acceso de red público en la cuenta de almacenamiento del estado, protegida solo por Entra ID | Aceptada | 2026-12-05 |
| [004](ADR-004.md) | Conceder todos los roles desde bootstrap/, ninguno desde el pipeline | Aceptada | 2026-12-06 |
| [005](ADR-005.md) | Mantener el acceso de red público en el Key Vault, protegido solo por Entra ID | Aceptada | 2026-12-10 |
| [006](ADR-006.md) | Iniciar sesión en las VM con Entra ID a través de Bastion Basic | Aceptada | 2026-12-10 |
