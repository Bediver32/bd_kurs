BEGIN;
SET LOCAL search_path=activity,pg_catalog;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL plpgsql.check_asserts=on;
SET LOCAL ROLE role_catalog;
INSERT INTO app_sections(name) VALUES ('Feed'),('Empty');
SET LOCAL ROLE role_app_service;
DO $$
DECLARE u uuid; d uuid; s uuid; v uuid; a uuid;
BEGIN
 u:=register_user('demo@example.org','Demo');
 d:=add_device('Phone',NULL);
 SELECT id INTO a FROM app_sections WHERE name='Feed';
 s:=start_session(d,'192.0.2.1');
 BEGIN
  PERFORM start_session(d,'192.0.2.2');
  ASSERT false;
 EXCEPTION WHEN unique_violation THEN NULL; END;
 v:=enter_section(s,a);
 PERFORM record_action(v,'open');
 BEGIN
  PERFORM sign_in(s,gen_random_uuid(),'::1');
  ASSERT false;
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 PERFORM record_action(v,'after_rollback');
 s:=sign_in(s,u,'::1');
 BEGIN
  PERFORM record_action(v,'late');
  ASSERT false;
 EXCEPTION WHEN raise_exception THEN
  ASSERT SQLERRM='Visit not open'; END;
 v:=enter_section(s,a);
 PERFORM record_action(v,'view');
 v:=enter_section(s,a);
 PERFORM leave_section(v);
 PERFORM finish_session(s);
 ASSERT (get_profile(u)->>'sessions')::int=1;
 ASSERT (SELECT count(*) FROM get_user_activity_history(u))=2;
 BEGIN
  PERFORM 1 FROM users;
  ASSERT false;
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
DO $$
DECLARE u uuid; d uuid; s uuid; v uuid;
BEGIN
 SELECT id INTO STRICT u FROM users;
 SELECT id INTO STRICT d FROM devices;
 INSERT INTO sessions(user_id,device_id,ip_address,start_time,
 end_time,duration_seconds)
 SELECT u,d,'192.0.2.3',ts,ts+interval '20 min',1200
 FROM generate_series(timestamp '2025-01-01 23:50',
 timestamp '2025-01-09 23:50',interval '1 day') ts;
 ASSERT NOT EXISTS(SELECT FROM active_users());
 INSERT INTO sessions(user_id,device_id,ip_address,start_time,
 end_time,duration_seconds)
 VALUES(u,d,'::1','2025-02-01','2025-02-01 00:01',60)
 RETURNING id INTO s;
 INSERT INTO section_visits(session_id,section_id,start_time,end_time)
 SELECT s,id,'2025-02-01','2025-02-01 00:01'
 FROM app_sections WHERE name='Feed' RETURNING id INTO v;
 INSERT INTO metrics(section_visit_id,action_name,action_time)
 SELECT v,'tap','2025-02-01' FROM generate_series(1,97);
 ASSERT NOT EXISTS(SELECT FROM popular_sections());
 INSERT INTO metrics(section_visit_id,action_name,action_time)
 VALUES(v,'tap','2025-02-01');
END $$;
SET LOCAL ROLE role_analyst;
DO $$
BEGIN
 ASSERT (SELECT count(*) FROM active_users())=1;
 ASSERT (SELECT count(*) FROM popular_sections())=1;
 ASSERT (SELECT count(*) FROM engagement())=1;
 ASSERT (SELECT count(*) FROM section_month())=2;
 ASSERT (SELECT seconds FROM time_report('2025-01-02',
 '2025-01-02 01:00'))=600;
END $$;
SELECT * FROM active_users();
SELECT * FROM popular_sections();
SELECT * FROM time_report('2025-01-02','2025-01-02 01:00');
SET LOCAL ROLE role_support;
DO $$
BEGIN
 PERFORM log_id FROM audit_log;
 BEGIN
  PERFORM old_value FROM audit_log;
  ASSERT false;
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SET LOCAL ROLE role_auditor;
SELECT table_name, count(*) FROM audit_log GROUP BY 1 ORDER BY 1;
ROLLBACK;
