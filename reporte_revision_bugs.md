# Reporte de Revisión de Código: Sistema de Inscripciones

Este documento detalla los 5 bugs lógicos encontrados en el Stored Procedure `sp_inscribir_alumnos` y el trigger `trg_log_inscripcion`, su impacto en el sistema y las correcciones aplicadas.

---

### 1. Concurrencia y Bloqueo de Filas (Bug de Carrera)

- **Identificación:** En la sección donde se leen los datos del alumno (Originalmente línea 149-150).
  - _Código erróneo:_ `SELECT * INTO v_alumno FROM alumnos WHERE id = v_alumno_id FOR UPDATE;`
- **Impacto:** El bloqueo (`FOR UPDATE`) se aplica a la fila del **alumno**, no a la del **curso**. Si 10 alumnos intentan inscribirse al mismo tiempo al último cupo de un curso, todos leerán que hay "1" lugar disponible simultáneamente, todos entrarán, y el curso terminará con cupo negativo (-9).
  - **Administrador:** Ve cursos sobre-inscritos (más alumnos que capacidad).
  - **Inconsistencia:** La regla de negocio `cupo_disponible >= 0` se rompe o genera errores de base de datos.
- **Corrección:** Mover el bloqueo a la fila del curso.
  ```sql
  SELECT cupo_disponible INTO v_cupo FROM cursos
  WHERE id = p_curso_id FOR UPDATE;
  ```

### 2. Control Transaccional en Ciclos

- **Identificación:** Al final del ciclo `FOREACH` (Originalmente línea 203).
  - _Código erróneo:_ `COMMIT;` dentro del loop sin manejo de excepciones.
- **Impacto:** Ejecutar un `COMMIT` dentro de un procedimiento que es llamado desde otro bloque atómico (como un `DO` o una función) causa un error de terminación de transacción. Además, si el proceso falla a la mitad del array, los alumnos procesados antes del fallo quedan inscritos pero el resto no, sin posibilidad de un rollback limpio de la operación por lotes.
  - **Administrador:** Recibe errores de sistema inesperados al intentar inscribir grupos de alumnos.
- **Corrección:** Eliminar el `COMMIT` manual y envolver el `INSERT` en un bloque `BEGIN...EXCEPTION` para que la falla de un alumno no detenga todo el proceso.

### 3. Doble Descuento de Cupo (Interacción Trigger-Procedure)

- **Identificación:** Dentro del procedure (Originalmente línea 199).
  - _Código erróneo:_ `UPDATE cursos SET cupo_disponible = cupo_disponible - 1 ...` mientras que el trigger `trg_log_inscripcion` hace lo mismo.
- **Impacto:** Cada inscripción exitosa descuenta **2 lugares** del cupo disponible.
  - **Alumno:** Se le niega la inscripción a cursos que todavía tienen lugares reales porque el sistema "cree" que ya se llenaron.
  - **Administrador:** Ve cursos vacíos pero marcados como llenos, perdiendo ingresos o eficiencia.
- **Corrección:** Eliminar la actualización manual en el procedure; dejar que el trigger centralice la lógica.

### 4. Parámetro de Salida no Asignado

- **Identificación:** El parámetro `p_inscritos` (Línea 124 y final del procedure).
  - _Problema:_ Nunca se inicializa ni se le asigna el conteo final.
- **Impacto:** El sistema que llama al procedure siempre recibe `NULL`.
  - **Sistema/Frontend:** No sabe cuántos alumnos se inscribieron realmente. Puede mostrar mensajes erróneos como "0 inscritos" aunque la base de datos sí los guardó.
- **Corrección:** Inicializar en 0 e incrementar en cada éxito.
  ```sql
  p_inscritos := 0; -- Al inicio
  p_inscritos := p_inscritos + 1; -- Tras cada INSERT exitoso
  ```

### 5. Manejo de NULLs en Prerrequisitos

- **Identificación:** Consulta de validación de prerrequisitos (Originalmente líneas 171-179).
  - _Código erróneo:_ Uso de `NOT IN` con una subconsulta que puede devolver `NULL`.
- **Impacto:** Si un curso tiene prerrequisitos mal configurados (con valores NULL en la tabla `prerrequisitos`), la cláusula `NOT IN` devuelve `UNKNOWN`, lo que causa que la validación falle y bloquee a alumnos que **sí** cumplen con todo.
  - **Alumno:** No puede inscribirse a pesar de cumplir los requisitos.
- **Corrección:** Usar una lógica de `NOT EXISTS` que es inmune a los efectos colaterales de los valores `NULL`.

---

## Priorización: Los 3 Bugs más Críticos

Si solo se pudieran arreglar 3 bugs antes de producción, el orden sería:

1.  **Doble Descuento de Cupo (Bug 3):** Es el más grave para la operación diaria. Inutiliza el sistema al "agotar" los cursos el doble de rápido de lo real, causando quejas masivas de alumnos y subutilización de recursos.
2.  **Concurrencia (Bug 1):** Es vital para la integridad de los datos. Sin esto, el sistema no puede garantizar que se respete el cupo máximo bajo carga real (cuando cientos de alumnos pican "Inscribir" al mismo tiempo).
3.  **Control Transaccional (Bug 2):** Crucial para la estabilidad técnica. Si el procedure arroja errores de "invalid transaction termination", el sistema simplemente dejará de funcionar para el usuario final, bloqueando las inscripciones.

# Arturo Yion Jaime - 243602
