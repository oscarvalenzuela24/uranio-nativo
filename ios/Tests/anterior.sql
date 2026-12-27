-- Misma estructura que la base de la app anterior, con datos inventados.
CREATE TABLE tasks (id TEXT PRIMARY KEY, titulo TEXT, descripcion TEXT, fecha_limite TEXT, origen TEXT, tipo TEXT, materia TEXT, entregada INTEGER);
INSERT INTO tasks VALUES ('m1','Maqueta','', '2030-03-04T18:00:00.000','manual','proyecto','otras',0);
INSERT INTO tasks VALUES ('c1','Lectura','', NULL,'classroom','tarea','otras',1);
CREATE TABLE horario (dia INTEGER, orden INTEGER, inicio TEXT, fin TEXT, materia TEXT, docente TEXT, salon TEXT, receso INTEGER);
INSERT INTO horario VALUES (1,0,'7:00','7:50','Materia A','Docente','A-1',0);
CREATE TABLE asistencias_limite (id INTEGER PRIMARY KEY, materia_nombre TEXT, limite_faltas INTEGER, faltas_acumuladas INTEGER);
INSERT INTO asistencias_limite VALUES (1,'Materia A',10,3);
CREATE TABLE materia_promedios (id INTEGER PRIMARY KEY, materia_nombre TEXT, nota_meta REAL);
INSERT INTO materia_promedios VALUES (1,'Materia A',70);
CREATE TABLE rubros_evaluacion (id INTEGER PRIMARY KEY, materia_id INTEGER, nombre_rubro TEXT, porcentaje REAL, nota_obtenida REAL);
INSERT INTO rubros_evaluacion VALUES (1,1,'Examen',40,80);
INSERT INTO rubros_evaluacion VALUES (2,1,'Tareas',60,NULL);
CREATE TABLE examenes (id INTEGER PRIMARY KEY, fecha TEXT, hora TEXT, materia TEXT);
INSERT INTO examenes VALUES (1,'2030-03-05','09:00','Materia A');
