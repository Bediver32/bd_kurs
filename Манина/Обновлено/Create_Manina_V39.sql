-- Вариант 39. Учёт сессий пользователей приложения. PostgreSQL 16, psql.
-- Запуск из каталога с файлом: psql -X -U postgres -d postgres -f Create_Manina_V39.sql
-- Только для новой БД. Существующую course39 скрипт не изменяет.
\set ON_ERROR_STOP on
\set AUTOCOMMIT on
\encoding UTF8
CREATE DATABASE course39 WITH TEMPLATE template0 ENCODING 'UTF8';
\connect course39
-- Роли общие для всего кластера. При совпадении имён создаём отдельный комплект.
SELECT EXISTS (SELECT FROM pg_roles WHERE rolname IN (
    'role_app_owner', 'role_app_service', 'role_etl', 'role_cleanup', 'role_catalog', 'role_support', 'role_analyst', 'role_auditor'
)) AS use_prefix \gset
\if :use_prefix
\echo Используются отдельные роли с префиксом v39_.
\set role_app_owner v39_role_app_owner
\set role_app_service v39_role_app_service
\set role_etl v39_role_etl
\set role_cleanup v39_role_cleanup
\set role_catalog v39_role_catalog
\set role_support v39_role_support
\set role_analyst v39_role_analyst
\set role_auditor v39_role_auditor
\else
\set role_app_owner role_app_owner
\set role_app_service role_app_service
\set role_etl role_etl
\set role_cleanup role_cleanup
\set role_catalog role_catalog
\set role_support role_support
\set role_analyst role_analyst
\set role_auditor role_auditor
\endif
BEGIN;
CREATE ROLE :"role_app_owner" NOLOGIN;
CREATE ROLE :"role_app_service" NOLOGIN;
CREATE ROLE :"role_etl" NOLOGIN;
CREATE ROLE :"role_cleanup" NOLOGIN;
CREATE ROLE :"role_catalog" NOLOGIN;
CREATE ROLE :"role_support" NOLOGIN;
CREATE ROLE :"role_analyst" NOLOGIN;
CREATE ROLE :"role_auditor" NOLOGIN;
CREATE SCHEMA activity AUTHORIZATION :"role_app_owner";
SET LOCAL ROLE :"role_app_owner";
SET LOCAL search_path = activity, pg_catalog;
SET LOCAL TIME ZONE 'UTC';
REVOKE ALL ON SCHEMA activity FROM PUBLIC;
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
CREATE TABLE users (
    id UUID DEFAULT gen_random_uuid() NOT NULL,
    login_email TEXT UNIQUE NOT NULL
        CHECK (login_email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}$'),
    name TEXT NOT NULL CHECK (btrim(name) <> ''),
    registration_date DATE DEFAULT CURRENT_DATE NOT NULL CHECK (registration_date <= CURRENT_DATE),
    CONSTRAINT pk_users PRIMARY KEY (id)
);
CREATE TABLE devices (
    id UUID DEFAULT gen_random_uuid() NOT NULL,
    device_type TEXT NOT NULL CHECK (btrim(device_type) <> ''),
    platform TEXT CHECK (btrim(platform) <> ''),
    CONSTRAINT pk_devices PRIMARY KEY (id)
);
CREATE TABLE app_sections (
    id UUID DEFAULT gen_random_uuid() NOT NULL,
    name TEXT NOT NULL CHECK (btrim(name) <> ''),
    CONSTRAINT pk_app_sections PRIMARY KEY (id)
);
CREATE TABLE sessions (
    id UUID DEFAULT gen_random_uuid() NOT NULL,
    user_id UUID,
    device_id UUID NOT NULL,
    ip_address TEXT NOT NULL
        CHECK (position('/' in ip_address)=0 AND
          (family(ip_address::inet)=6 OR ip_address ~ '^[0-9]+([.][0-9]+){3}$')),
    start_time TIMESTAMP DEFAULT statement_timestamp() NOT NULL,
    end_time TIMESTAMP CHECK (end_time >= start_time),
    duration_seconds BIGINT CHECK (duration_seconds >= 0),
    CONSTRAINT pk_sessions PRIMARY KEY (id),
    CONSTRAINT fk_sessions_user FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_sessions_device FOREIGN KEY (device_id)
        REFERENCES devices(id)
        ON DELETE RESTRICT
);
CREATE TABLE section_visits (
    id UUID DEFAULT gen_random_uuid() NOT NULL,
    session_id UUID NOT NULL,
    section_id UUID NOT NULL,
    start_time TIMESTAMP DEFAULT statement_timestamp() NOT NULL,
    end_time TIMESTAMP CHECK (end_time >= start_time),
    CONSTRAINT pk_section_visits PRIMARY KEY (id),
    CONSTRAINT fk_section_visits_session FOREIGN KEY (session_id)
        REFERENCES sessions(id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_section_visits_section FOREIGN KEY (section_id)
        REFERENCES app_sections(id)
        ON DELETE RESTRICT
);
CREATE TABLE metrics (
    id UUID DEFAULT gen_random_uuid() NOT NULL,
    section_visit_id UUID NOT NULL,
    action_name TEXT NOT NULL CHECK (btrim(action_name) <> ''),
    action_time TIMESTAMP DEFAULT statement_timestamp() NOT NULL,
    CONSTRAINT pk_metrics PRIMARY KEY (id),
    CONSTRAINT fk_metrics_section_visit FOREIGN KEY (section_visit_id)
        REFERENCES section_visits(id)
        ON DELETE RESTRICT
);
ALTER TABLE sessions ADD CONSTRAINT sessions_past
 CHECK (start_time <= (clock_timestamp() AT TIME ZONE 'UTC'));
ALTER TABLE section_visits ADD CONSTRAINT visits_past
 CHECK (start_time <= (clock_timestamp() AT TIME ZONE 'UTC'));
CREATE UNIQUE INDEX one_session ON sessions(device_id)
 WHERE end_time IS NULL;
CREATE UNIQUE INDEX one_visit ON section_visits(session_id)
 WHERE end_time IS NULL;
CREATE INDEX user_time ON sessions(user_id,start_time);
CREATE INDEX visit_time ON section_visits(session_id,start_time);
CREATE INDEX metric_time ON metrics(section_visit_id,action_time);

CREATE TABLE audit_log (
 log_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 table_name text NOT NULL, action_type text NOT NULL,
 record_id uuid NOT NULL, old_value jsonb, new_value jsonb,
 changed_by text NOT NULL, changed_at timestamptz DEFAULT now() NOT NULL
);
CREATE INDEX audit_row ON audit_log(table_name,record_id);
CREATE INDEX audit_date ON audit_log(changed_at);
CREATE FUNCTION audit_accounts_changes()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
BEGIN
 INSERT INTO audit_log(table_name,action_type,record_id,
                       old_value,new_value,changed_by)
 VALUES(TG_TABLE_NAME,TG_OP,coalesce(NEW.id,OLD.id),
        to_jsonb(OLD),to_jsonb(NEW),session_user);
 RETURN NULL;
END;
$$;
CREATE TRIGGER audit_users
 AFTER INSERT OR UPDATE OR DELETE ON users
 FOR EACH ROW EXECUTE FUNCTION audit_accounts_changes();
CREATE TRIGGER audit_devices
 AFTER INSERT OR UPDATE OR DELETE ON devices
 FOR EACH ROW EXECUTE FUNCTION audit_accounts_changes();
CREATE TRIGGER audit_app_sections
 AFTER INSERT OR UPDATE OR DELETE ON app_sections
 FOR EACH ROW EXECUTE FUNCTION audit_accounts_changes();
CREATE TRIGGER audit_sessions
 AFTER INSERT OR UPDATE OR DELETE ON sessions
 FOR EACH ROW EXECUTE FUNCTION audit_accounts_changes();
CREATE TRIGGER audit_section_visits
 AFTER INSERT OR UPDATE OR DELETE ON section_visits
 FOR EACH ROW EXECUTE FUNCTION audit_accounts_changes();
CREATE TRIGGER audit_metrics
 AFTER INSERT OR UPDATE OR DELETE ON metrics
 FOR EACH ROW EXECUTE FUNCTION audit_accounts_changes();
CREATE FUNCTION register_user(mail text, person text)
RETURNS uuid
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
INSERT INTO users(login_email,name)
 VALUES(lower(trim(mail)),person) RETURNING id;
$$;
CREATE FUNCTION add_device(kind text, os text)
RETURNS uuid
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
INSERT INTO devices(device_type,platform)
 VALUES(kind,os) RETURNING id;
$$;
CREATE FUNCTION get_profile(uid uuid)
RETURNS jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
SELECT jsonb_build_object('id',u.id,'name',u.name,
 'email',u.login_email,'registered',u.registration_date,
 'sessions',count(s.id),'seconds',coalesce(sum(s.duration_seconds),0))
FROM users u LEFT JOIN sessions s ON s.user_id=u.id
WHERE u.id=uid GROUP BY u.id;
$$;
CREATE FUNCTION start_session(dev uuid, addr text, uid uuid DEFAULT NULL)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
DECLARE sid uuid;
BEGIN
 PERFORM 1 FROM devices WHERE id=dev FOR UPDATE;
 INSERT INTO sessions(device_id,ip_address,user_id,start_time)
 VALUES(dev,addr,uid,clock_timestamp()) RETURNING id INTO sid;
 RETURN sid;
END;
$$;
CREATE FUNCTION finish_session(sid uuid)
RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
DECLARE ts timestamp; seconds bigint;
BEGIN
 PERFORM 1 FROM sessions WHERE id=sid AND end_time IS NULL
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Session not open'; END IF;
 ts:=clock_timestamp();
 UPDATE section_visits SET end_time=ts
 WHERE session_id=sid AND end_time IS NULL;
 UPDATE sessions SET end_time=ts,
 duration_seconds=floor(extract(epoch FROM ts-start_time))
 WHERE id=sid RETURNING duration_seconds INTO seconds;
 RETURN seconds;
END;
$$;
CREATE FUNCTION sign_in(sid uuid, uid uuid, addr text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
DECLARE dev uuid;
BEGIN
 IF uid IS NULL THEN RAISE EXCEPTION 'Missing user'; END IF;
 SELECT device_id INTO STRICT dev FROM sessions
 WHERE id=sid AND user_id IS NULL AND end_time IS NULL FOR UPDATE;
 PERFORM finish_session(sid);
 RETURN start_session(dev,addr,uid);
END;
$$;
CREATE FUNCTION enter_section(sid uuid, section uuid)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
DECLARE ts timestamp; vid uuid;
BEGIN
 PERFORM 1 FROM sessions WHERE id=sid AND end_time IS NULL
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Session not open'; END IF;
 ts:=clock_timestamp();
 UPDATE section_visits SET end_time=ts
 WHERE session_id=sid AND end_time IS NULL;
 INSERT INTO section_visits(session_id,section_id,start_time)
 VALUES(sid,section,ts) RETURNING id INTO vid;
 RETURN vid;
END;
$$;
CREATE FUNCTION record_action(vid uuid, label text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
DECLARE mid uuid;
BEGIN
 PERFORM 1 FROM section_visits WHERE id=vid AND end_time IS NULL
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Visit not open'; END IF;
 INSERT INTO metrics(section_visit_id,action_name,action_time)
 VALUES(vid,label,clock_timestamp()) RETURNING id INTO mid;
 RETURN mid;
END;
$$;
CREATE FUNCTION leave_section(vid uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
BEGIN
 UPDATE section_visits SET end_time=clock_timestamp()
 WHERE id=vid AND end_time IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Visit not open'; END IF;
END;
$$;
CREATE OR REPLACE FUNCTION get_user_activity_history(p_user_id UUID)
RETURNS TABLE (
    session_start TIMESTAMP,
    session_end   TIMESTAMP,
    device_type   TEXT,
    platform      TEXT,
    section_name  TEXT,
    action_name   TEXT,
    action_time   TIMESTAMP
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
AS $$
BEGIN
    -- Проверка существования пользователя
    IF NOT EXISTS (SELECT 1 FROM users u WHERE u.id = p_user_id) THEN
        RAISE EXCEPTION 'User not found';
    END IF;
    RETURN QUERY
    SELECT s.start_time,
           s.end_time,
           d.device_type,
           d.platform,
           a.name,
           m.action_name,
           m.action_time
    FROM sessions s
    JOIN devices d              ON d.id = s.device_id
    LEFT JOIN section_visits sv ON sv.session_id = s.id
    LEFT JOIN app_sections a    ON a.id = sv.section_id
    LEFT JOIN metrics m         ON m.section_visit_id = sv.id
    WHERE s.user_id = p_user_id  -- все сессии, в т.ч. без длительности
    ORDER BY s.start_time DESC, sv.start_time, m.action_time;
END;
$$;
CREATE FUNCTION active_users()
RETURNS SETOF jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
SELECT to_jsonb(q) FROM (
SELECT 
       u.id                         AS user_id,
       COUNT(*)                     AS total_sessions,
       COALESCE(ROUND(SUM(s.duration_seconds) / 60.0), 0)::int
                                    AS total_minutes,
       COUNT(DISTINCT s.device_id)  AS unique_devices
FROM users u
JOIN sessions s ON s.user_id = u.id
GROUP BY u.id
HAVING COUNT(*) > 10
ORDER BY total_minutes DESC
) q;
$$;
CREATE FUNCTION popular_sections()
RETURNS SETOF jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
SELECT to_jsonb(q) FROM (
SELECT a.name                         AS section_name,
       COUNT(DISTINCT sv.session_id)  AS unique_sessions,
       COUNT(DISTINCT m.id)           AS unique_actions
FROM app_sections a
JOIN section_visits sv ON sv.section_id = a.id
LEFT JOIN metrics m         ON m.section_visit_id = sv.id
GROUP BY a.id, a.name
HAVING COUNT(DISTINCT m.id) > 100
   AND COUNT(DISTINCT sv.session_id) > (


        SELECT AVG(t.sessions_cnt)
        FROM (SELECT COUNT(DISTINCT sv2.session_id) AS sessions_cnt
              FROM app_sections a2
              LEFT JOIN section_visits sv2 ON sv2.section_id = a2.id
              GROUP BY a2.id) AS t
   )
ORDER BY unique_actions DESC
) q;
$$;
CREATE FUNCTION engagement()
RETURNS SETOF jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
SELECT to_jsonb(q) FROM (
WITH user_stats AS (
    SELECT u.id,
           u.name,
           COUNT(*) AS total_sessions,
           COALESCE(ROUND(SUM(s.duration_seconds) / 60.0), 0)::int
               AS total_minutes
    FROM users u
    JOIN sessions s ON s.user_id = u.id
    GROUP BY u.id, u.name
),
last_session AS (
    SELECT s.user_id,
           s.start_time::date AS last_session_date,
           ROW_NUMBER() OVER (PARTITION BY s.user_id
                              ORDER BY s.start_time DESC) AS rn
    FROM sessions s
    WHERE s.user_id IS NOT NULL
)
SELECT us.id,
       us.total_sessions,
       us.total_minutes,
       DENSE_RANK() OVER (ORDER BY us.total_minutes DESC)
           AS duration_rank,
       MAX(us.total_minutes) OVER () - us.total_minutes
           AS diff_from_max_minutes,
       ls.last_session_date,
       CASE
           WHEN us.total_minutes >= 300 THEN 'Very High'
           WHEN us.total_minutes >= 120 THEN 'High'
           WHEN us.total_minutes >= 30  THEN 'Medium'
           ELSE 'Low'
       END AS engagement_level
FROM user_stats us
JOIN last_session ls ON ls.user_id = us.id AND ls.rn = 1
ORDER BY duration_rank, us.id
) q;
$$;
CREATE FUNCTION section_month()
RETURNS SETOF jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
SELECT to_jsonb(q) FROM (
WITH recent_activity AS (


    SELECT a.id    AS section_id,
           a.name  AS section_name,
           s.user_id,
           s.id    AS session_id,
           m.id    AS metric_id
    FROM app_sections a
    LEFT JOIN (section_visits sv
               JOIN sessions s
                 ON s.id = sv.session_id
                AND s.start_time >= statement_timestamp() - interval '30 days'
                AND s.start_time < statement_timestamp())
           ON sv.section_id = a.id
    LEFT JOIN metrics m ON m.section_visit_id = sv.id),
section_stats AS (

    SELECT section_id,
           section_name,
           COUNT(DISTINCT user_id)    AS unique_users,
           COUNT(DISTINCT session_id) AS sessions_count,
           COUNT(metric_id)           AS total_actions,
           COALESCE(ROUND(COUNT(metric_id)::numeric
                    / NULLIF(COUNT(DISTINCT session_id), 0), 2), 0)
               ::numeric(10,2)        AS avg_actions_per_session
    FROM recent_activity
    GROUP BY section_id, section_name),
section_report AS (

    SELECT section_name,
           unique_users,
           sessions_count,
           total_actions,
           avg_actions_per_session,
           CASE
               WHEN unique_users > 50  THEN 'Very Popular'
               WHEN unique_users >= 20 THEN 'Popular'
               WHEN unique_users >= 5  THEN 'Moderate'
               ELSE 'Rare'
           END AS popularity
    FROM section_stats)
SELECT *
FROM section_report
ORDER BY unique_users DESC, total_actions DESC
) q;
$$;
CREATE FUNCTION time_report(lo timestamp, hi timestamp)
RETURNS TABLE(guest boolean, sessions_count bigint, seconds numeric)
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, activity, pg_temp
SET timezone = 'UTC' AS $$
SELECT user_id IS NULL, count(*),
 sum(extract(epoch FROM least(end_time,hi)-greatest(start_time,lo)))
FROM sessions WHERE end_time IS NOT NULL AND lo<hi
 AND start_time<hi AND end_time>lo AND end_time>start_time
GROUP BY user_id IS NULL;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA activity FROM PUBLIC;
GRANT USAGE ON SCHEMA activity TO :"role_app_service",:"role_catalog",
 :"role_analyst",:"role_support",:"role_auditor";
GRANT SELECT, INSERT, UPDATE(name) ON app_sections TO :"role_catalog";
GRANT SELECT ON app_sections TO :"role_app_service";
GRANT SELECT ON audit_log TO :"role_auditor";
GRANT SELECT(log_id,table_name,record_id,action_type,
 changed_at,changed_by) ON audit_log TO :"role_support";
GRANT EXECUTE ON FUNCTION register_user TO :"role_app_service";
GRANT EXECUTE ON FUNCTION add_device TO :"role_app_service";
GRANT EXECUTE ON FUNCTION get_profile TO :"role_app_service";
GRANT EXECUTE ON FUNCTION start_session TO :"role_app_service";
GRANT EXECUTE ON FUNCTION finish_session TO :"role_app_service";
GRANT EXECUTE ON FUNCTION sign_in TO :"role_app_service";
GRANT EXECUTE ON FUNCTION enter_section TO :"role_app_service";
GRANT EXECUTE ON FUNCTION record_action TO :"role_app_service";
GRANT EXECUTE ON FUNCTION leave_section TO :"role_app_service";
GRANT EXECUTE ON FUNCTION get_user_activity_history TO :"role_app_service";
GRANT EXECUTE ON FUNCTION active_users TO :"role_analyst";
GRANT EXECUTE ON FUNCTION popular_sections TO :"role_analyst";
GRANT EXECUTE ON FUNCTION engagement TO :"role_analyst";
GRANT EXECUTE ON FUNCTION section_month TO :"role_analyst";
GRANT EXECUTE ON FUNCTION time_report TO :"role_analyst";
GRANT USAGE ON SCHEMA activity TO :"role_etl",:"role_cleanup";
GRANT INSERT ON users,devices,app_sections,sessions,
 section_visits,metrics TO :"role_etl";
GRANT TRUNCATE ON users,devices,app_sections,sessions,
 section_visits,metrics TO :"role_cleanup";
COMMIT;

SELECT current_database() AS database_name,
 (SELECT count(*) FROM pg_tables WHERE schemaname='activity') AS tables,
 (SELECT count(*) FROM pg_proc WHERE pronamespace='activity'::regnamespace) AS functions,
 (SELECT count(*) FROM pg_trigger t JOIN pg_class c ON t.tgrelid=c.oid
  WHERE c.relnamespace='activity'::regnamespace AND NOT t.tgisinternal) AS triggers;
