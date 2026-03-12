-- ACTIVIDAD D: El Procedure Que Falla
-- Base de Datos Avanzadas · UP Chiapas
-- Mtro. Ramsés Alejandro Camas Nájera
-- ============================================================
-- Este código COMPILA y EJECUTA sin errores de sintaxis.
-- Contiene 5 bugs LÓGICOS que debes encontrar.
-- ============================================================

DROP TABLE IF EXISTS inscripciones CASCADE;
DROP TABLE IF EXISTS prerrequisitos CASCADE;
DROP TABLE IF EXISTS cursos CASCADE;
DROP TABLE IF EXISTS alumnos CASCADE;
DROP TABLE IF EXISTS log_inscripciones CASCADE;

-- ==================== TABLAS ====================

CREATE TABLE alumnos (
    id SERIAL PRIMARY KEY,
    nombre VARCHAR(100) NOT NULL,
    matricula VARCHAR(20) UNIQUE NOT NULL,
    semestre INT NOT NULL CHECK (semestre BETWEEN 1 AND 12),
    activo BOOLEAN DEFAULT true
);

CREATE TABLE cursos (
    id SERIAL PRIMARY KEY,
    nombre VARCHAR(100) NOT NULL,
    clave VARCHAR(10) UNIQUE NOT NULL,
    cupo_maximo INT NOT NULL CHECK (cupo_maximo > 0),
    cupo_disponible INT NOT NULL CHECK (cupo_disponible >= 0),
    semestre_minimo INT DEFAULT 1,
    activo BOOLEAN DEFAULT true
);

-- Tabla de prerrequisitos: para inscribirse a un curso,
-- el alumno debe haber aprobado los cursos listados aquí.
-- Si un curso NO tiene prerrequisitos, NO aparece en esta tabla.
CREATE TABLE prerrequisitos (
    id SERIAL PRIMARY KEY,
    curso_id INT NOT NULL REFERENCES cursos(id),
    prerrequisito_id INT REFERENCES cursos(id)
);

CREATE TABLE inscripciones (
    id SERIAL PRIMARY KEY,
    alumno_id INT NOT NULL REFERENCES alumnos(id),
    curso_id INT NOT NULL REFERENCES cursos(id),
    fecha TIMESTAMP DEFAULT now(),
    estado VARCHAR(20) DEFAULT 'ACTIVA',
    UNIQUE(alumno_id, curso_id)
);

CREATE TABLE log_inscripciones (
    id SERIAL PRIMARY KEY,
    alumno_id INT,
    curso_id INT,
    accion VARCHAR(50),
    detalle TEXT,
    fecha TIMESTAMP DEFAULT now()
);

-- ==================== DATOS DE PRUEBA ====================

INSERT INTO alumnos (nombre, matricula, semestre) VALUES
('Ana García', '2024001', 5),
('Carlos Mendoza', '2024002', 3),
('Diana Torres', '2024003', 7),
('Eduardo Ramírez', '2024004', 2),
('Fernanda López', '2024005', 6);

INSERT INTO cursos (nombre, clave, cupo_maximo, cupo_disponible, semestre_minimo) VALUES
('Base de Datos Avanzadas', 'BDA-501', 30, 5, 5),
('Programación Web', 'PW-301', 35, 10, 3),
('Inteligencia Artificial', 'IA-601', 25, 2, 6),
('Estructuras de Datos', 'ED-201', 40, 15, 2),
('Redes de Computadoras', 'RC-401', 30, 8, 4);

-- Prerrequisitos:
-- BDA-501 requiere ED-201
-- IA-601 requiere BDA-501
-- RC-401 requiere PW-301
-- PW-301 y ED-201 NO tienen prerrequisitos (no aparecen aquí)
INSERT INTO prerrequisitos (curso_id, prerrequisito_id) VALUES
(1, 4),   -- BDA requiere Estructuras de Datos
(3, 1),   -- IA requiere BDA
(5, 2);   -- Redes requiere Prog Web

-- Inscripciones previas aprobadas (para validar prerrequisitos)
INSERT INTO inscripciones (alumno_id, curso_id, estado) VALUES
(1, 4, 'APROBADA'),   -- Ana aprobó Estructuras de Datos
(1, 2, 'APROBADA'),   -- Ana aprobó Prog Web
(3, 4, 'APROBADA'),   -- Diana aprobó Estructuras de Datos
(3, 1, 'APROBADA');   -- Diana aprobó BDA

-- ==================== TRIGGER (con bug) ====================

CREATE OR REPLACE FUNCTION fn_log_inscripcion()
RETURNS TRIGGER AS $$
BEGIN
    -- Registrar en el log
    INSERT INTO log_inscripciones (alumno_id, curso_id, accion, detalle)
    VALUES (NEW.alumno_id, NEW.curso_id, 'INSCRIPCION',
            'Alumno inscrito al curso');

    -- Descontar cupo disponible
    UPDATE cursos SET cupo_disponible = cupo_disponible - 1
    WHERE id = NEW.curso_id;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_log_inscripcion
AFTER INSERT ON inscripciones
FOR EACH ROW
EXECUTE FUNCTION fn_log_inscripcion();

-- ==================== STORED PROCEDURE (con bugs) ====================

CREATE OR REPLACE PROCEDURE sp_inscribir_alumnos(
    IN p_curso_id INT,
    IN p_alumno_ids INT[],
    OUT p_inscritos INT
)
LANGUAGE plpgsql AS $$
DECLARE
    v_alumno_id INT;
    v_alumno RECORD;
    v_curso RECORD;
    v_cupo INT;
    v_cumple_prereq BOOLEAN;
BEGIN
    -- Inicializar parámetro de salida (BUG 4 FIX)
    p_inscritos := 0;

    -- Obtener información del curso
    SELECT * INTO v_curso FROM cursos WHERE id = p_curso_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curso con id % no existe', p_curso_id;
    END IF;

    IF v_curso.activo = false THEN
        RAISE EXCEPTION 'Curso % no está activo', v_curso.nombre;
    END IF;

    -- Iterar sobre cada alumno
    FOREACH v_alumno_id IN ARRAY p_alumno_ids
    LOOP

        SELECT * INTO v_alumno FROM alumnos
        WHERE id = v_alumno_id; -- Quitamos de aqui el FOR UPDATE y se lo pasamos a la tabla de curso

        IF NOT FOUND THEN
            RAISE NOTICE 'Alumno % no encontrado, saltando...', v_alumno_id;
            CONTINUE;
        END IF;

        SELECT cupo_disponible INTO v_cupo FROM cursos 
        WHERE id = p_curso_id FOR UPDATE; -- FOR UPDATE para evitar conflictos de carrera al hacer insert dentro de cursos o modificaciones porque es la tabla principal en la transaccion 

        -- Verificar semestre mínimo
        IF v_alumno.semestre < v_curso.semestre_minimo THEN
            RAISE NOTICE 'Alumno % no cumple semestre mínimo', v_alumno.nombre;
            CONTINUE;
        END IF;

        -- Verificar cupo disponible
        IF v_cupo <= 0 THEN
            RAISE NOTICE 'Sin cupo para %', v_alumno.nombre;
            CONTINUE;
        END IF;

        -- Verificar prerrequisitos con constraint
        SELECT NOT EXISTS (
            SELECT 1 FROM prerrequisitos p
            WHERE p.curso_id = p_curso_id
              AND p.prerrequisito_id IS NOT NULL 
              AND NOT EXISTS (
                  SELECT 1 FROM inscripciones i
                  WHERE i.alumno_id = v_alumno_id
                    AND i.curso_id = p.prerrequisito_id
                    AND i.estado = 'APROBADA'
              )
        ) INTO v_cumple_prereq;

        IF NOT v_cumple_prereq THEN
            RAISE NOTICE 'Alumno % no cumple prerrequisitos', v_alumno.nombre;
            CONTINUE;
        END IF;

        -- Verificar que no esté ya inscrito y revisar cualquier estado para evitar violación de unico
        IF EXISTS (SELECT 1 FROM inscripciones
                   WHERE alumno_id = v_alumno_id AND curso_id = p_curso_id) THEN
            RAISE NOTICE 'Alumno % ya tiene un registro de inscripción en este curso', v_alumno.nombre;
            CONTINUE;
        END IF;

        -- Inscribir al alumno
        BEGIN
            INSERT INTO inscripciones (alumno_id, curso_id, estado)
            VALUES (v_alumno_id, p_curso_id, 'ACTIVA');

            -- Incrementar contador de inscritos (BUG 4 FIX)
            p_inscritos := p_inscritos + 1;

            RAISE NOTICE 'Alumno % inscrito exitosamente', v_alumno.nombre;
            EXCEPTION WHEN others THEN
            RAISE NOTICE 'Error al inscribir a %: %', v_alumno.nombre, SQLERRM;
        END;

    END LOOP;

END;
$$;

-- ==================== VERIFICACIÓN ====================
DO $$
BEGIN
    RAISE NOTICE '=== Código Actividad D cargado correctamente ===';
    RAISE NOTICE 'Alumnos: %', (SELECT COUNT(*) FROM alumnos);
    RAISE NOTICE 'Cursos: %', (SELECT COUNT(*) FROM cursos);
    RAISE NOTICE 'Prerrequisitos definidos: %', (SELECT COUNT(*) FROM prerrequisitos);
    RAISE NOTICE 'Inscripciones previas: %', (SELECT COUNT(*) FROM inscripciones);
    RAISE NOTICE 'Cupo disponible BDA-501: %', (SELECT cupo_disponible FROM cursos WHERE clave = 'BDA-501');
    RAISE NOTICE '';
    RAISE NOTICE 'Prueba sugerida:';
    RAISE NOTICE '  CALL sp_inscribir_alumnos(1, ARRAY[1,2,3,4,5], NULL);';
    RAISE NOTICE '  -- Luego verificar: SELECT * FROM cursos; SELECT * FROM inscripciones;';
END $$;