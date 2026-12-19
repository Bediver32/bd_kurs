-- Только для пустой учебной базы после Install_V39.sql.
-- Проверки выполняются в одной транзакции с откатом.
BEGIN;
SET LOCAL search_path=activity,pg_catalog;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL plpgsql.check_asserts=on;
DO $$
BEGIN
 ASSERT NOT EXISTS(SELECT FROM users) AND NOT EXISTS(SELECT FROM devices)
 AND NOT EXISTS(SELECT FROM app_sections) AND NOT EXISTS(SELECT FROM sessions)
 AND NOT EXISTS(SELECT FROM section_visits) AND NOT EXISTS(SELECT FROM metrics);
END $$;
CREATE TEMP TABLE keys ON COMMIT DROP AS
SELECT i, gen_random_uuid() u, gen_random_uuid() d, gen_random_uuid() a,
 gen_random_uuid() s, gen_random_uuid() v FROM generate_series(1,366) i;
GRANT SELECT ON keys TO role_etl;
SET LOCAL ROLE role_etl;
INSERT INTO users SELECT u,'u'||i||'@example.org','Пользователь '||i,
 date '2024-01-01'+i FROM keys WHERE i<=50;
INSERT INTO devices SELECT d,
 (ARRAY['Телефон','Планшет','ПК'])[1+i%3],
 CASE WHEN i%10<>0 THEN (ARRAY['Android','iOS','Linux'])[1+i%3] END
 FROM keys WHERE i<=70;
INSERT INTO app_sections SELECT a,
 (ARRAY['Главная','Каталог','Поиск','Профиль','Корзина',
 'Оформление заказа','Избранное','Настройки','Уведомления','Помощь'])[i]
 FROM keys WHERE i<=10;
INSERT INTO sessions
 SELECT k.s, CASE WHEN k.i%5<>0 THEN u.u END,d.d,
 CASE WHEN k.i%5=1 THEN '2001:db8::'||k.i ELSE '192.0.2.'||k.i END,
 ts, CASE WHEN k.i<=138 THEN ts+interval '10 minutes' END,
 CASE WHEN k.i<=138 THEN 600 END
 FROM keys k JOIN keys d ON d.i=1+(k.i-1)%70
 JOIN keys u ON u.i=1+(k.i-1-(k.i-1)/5)%50
 CROSS JOIN LATERAL (SELECT timestamp '2025-03-01'+k.i*interval '1 hour' ts) t
 WHERE k.i<=150;
INSERT INTO section_visits
 SELECT k.v,s.s,a.a,ts,ts+interval '2 minutes'
 FROM keys k JOIN keys s ON s.i=1+(k.i-1)%150
 JOIN keys a ON a.i=CASE WHEN s.i%5=0 THEN 1 ELSE 1+(k.i+k.i/10)%10 END
 CROSS JOIN LATERAL (SELECT timestamp '2025-03-01'+s.i*interval '1 hour'
   +((k.i-1)/150)*interval '3 minutes' ts) t;
INSERT INTO metrics(section_visit_id,action_name,action_time)
 SELECT k.v,'Нажатие',timestamp '2025-03-01'+(1+(k.i-1)%150)*interval '1 hour'
 +((k.i-1)/150)*interval '3 minutes'+(1+(g-1)/366)*interval '10 seconds'
 FROM generate_series(1,947) g JOIN keys k ON k.i=1+(g-1)%366;
DO $$
BEGIN
 BEGIN PERFORM 1 FROM users; ASSERT false;
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO sessions(device_id,ip_address,start_time)
 SELECT d,'::1',clock_timestamp()+interval '1 day' FROM keys WHERE i=1;
 ASSERT false; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN INSERT INTO section_visits(session_id,section_id,start_time)
 SELECT s,a,clock_timestamp()+interval '1 day' FROM keys WHERE i=1;
 ASSERT false; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET ROLE;
SELECT (SELECT count(*) FROM users) users,(SELECT count(*) FROM devices) devices,
 (SELECT count(*) FROM app_sections) sections,(SELECT count(*) FROM sessions) sessions,
 (SELECT count(*) FROM section_visits) visits,(SELECT count(*) FROM metrics) actions;
CREATE TEMP VIEW violations AS
 SELECT 'future' test, count(*) n FROM (
 SELECT start_time FROM sessions UNION ALL SELECT start_time FROM section_visits
 ) f WHERE start_time>clock_timestamp()
 UNION ALL SELECT 'device overlap',count(*) FROM sessions a JOIN sessions b
 ON a.device_id=b.device_id AND a.id<b.id
 WHERE tsrange(a.start_time,a.end_time) && tsrange(b.start_time,b.end_time)
 UNION ALL SELECT 'user overlap',count(*) FROM sessions a JOIN sessions b
 ON a.user_id=b.user_id AND a.id<b.id
 WHERE tsrange(a.start_time,a.end_time) && tsrange(b.start_time,b.end_time)
 UNION ALL SELECT 'registration',count(*) FROM sessions s JOIN users u ON u.id=s.user_id
 WHERE s.start_time::date<u.registration_date
 UNION ALL SELECT 'visit outside',count(*) FROM section_visits v JOIN sessions s ON s.id=v.session_id
 WHERE NOT tsrange(s.start_time,s.end_time) @> tsrange(v.start_time,v.end_time)
 UNION ALL SELECT 'visit overlap',count(*) FROM section_visits a JOIN section_visits b
 ON a.session_id=b.session_id AND a.id<b.id
 WHERE tsrange(a.start_time,a.end_time) && tsrange(b.start_time,b.end_time)
 UNION ALL SELECT 'guest',count(*) FROM section_visits v JOIN sessions s ON s.id=v.session_id
 JOIN app_sections a ON a.id=v.section_id WHERE s.user_id IS NULL AND a.name IN
 ('Профиль','Оформление заказа','Избранное','Настройки')
 UNION ALL SELECT 'action outside',count(*) FROM metrics m JOIN section_visits v ON v.id=m.section_visit_id
 WHERE NOT tsrange(v.start_time,v.end_time) @> m.action_time
 UNION ALL SELECT 'duration',count(*) FROM sessions WHERE duration_seconds IS DISTINCT FROM
 floor(extract(epoch FROM end_time-start_time))
 UNION ALL SELECT 'missing sessions',(SELECT count(*) FROM users u WHERE NOT EXISTS
 (SELECT FROM sessions WHERE user_id=u.id))+(SELECT count(*) FROM devices d WHERE NOT EXISTS
 (SELECT FROM sessions WHERE device_id=d.id));
TABLE violations;
DO $$ BEGIN ASSERT (SELECT sum(n)=0 FROM violations); END $$;
SET LOCAL ROLE role_cleanup;
DO $$
BEGIN
 BEGIN PERFORM 1 FROM sessions; ASSERT false;
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 ASSERT NOT has_table_privilege('audit_log','TRUNCATE');
END $$;
TRUNCATE metrics,section_visits,sessions,app_sections,devices,users;
RESET ROLE;
DO $$ BEGIN ASSERT NOT EXISTS(SELECT FROM sessions);
 ASSERT (SELECT count(*) FROM audit_log WHERE action_type='INSERT')>=1593;
END $$;
ROLLBACK;
