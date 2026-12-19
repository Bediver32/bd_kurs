-- Запуск администратором в отдельной учебной базе course_v51.
BEGIN;
SET LOCAL plpgsql.check_asserts=on;
DO $$
DECLARE
 u uuid:=gen_random_uuid(); other_id uuid:=gen_random_uuid();
 k uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); e2 uuid:=gen_random_uuid();
 b uuid; r uuid; result text; flag boolean;
BEGIN
 SET LOCAL ROLE role_etl;
 INSERT INTO my.clients(id,surname,name,login,phone_number) VALUES
 (u,'Тестов','Алексей','demo_51a','+70000000001'),
 (other_id,'Иванова','Анна','demo_51b','+70000000002');
 INSERT INTO my.employees(id,surname,name,position) VALUES
 (e,'Петров','Иван','Поддержка'),(e2,'Смирнова','Ольга','Безопасность');
 INSERT INTO my.cards(id,card_number,card_type,issue_date,client_id)
 SELECT CASE WHEN i=1 THEN k ELSE gen_random_uuid() END,
 repeat('*',12)||(1230+i)::text,'Дебетовая',current_date-30,u
 FROM generate_series(1,3) i;
 SET LOCAL ROLE role_portal;
 ASSERT jsonb_array_length(my.get_client_profile(u)->'cards')=3;
 ASSERT jsonb_array_length(my.get_client_profile(other_id)->'cards')=0;
 ASSERT NOT has_table_privilege('my.clients','SELECT');
 ASSERT NOT has_function_privilege('my.register_request(uuid,uuid,uuid,uuid,text)','EXECUTE');
 b:=my.block_own_card(u,k);
 ASSERT NOT EXISTS(SELECT FROM my.get_active_blocking(other_id,k));
 BEGIN
  PERFORM my.submit_unblock_request(other_id,k,b);
  ASSERT false;
 EXCEPTION WHEN raise_exception THEN ASSERT SQLERRM='Карта недоступна'; END;
 r:=my.submit_unblock_request(u,k,b);
 BEGIN
  PERFORM my.submit_unblock_request(u,k,b);
  ASSERT false;
 EXCEPTION WHEN raise_exception THEN ASSERT SQLERRM='Уже есть заявка в обработке'; END;
 SET LOCAL ROLE role_security;
 ASSERT NOT has_column_privilege('my.cards','status','UPDATE');
 ASSERT EXISTS(SELECT FROM my.get_pending_requests());
 PERFORM my.resolve_unblock_request(r,e2,false);
 ASSERT (SELECT status='заблокирована' FROM my.cards WHERE id=k);
 SET LOCAL ROLE role_support;
 ASSERT NOT has_column_privilege('my.clients','login','SELECT');
 r:=my.submit_support_request(e,k,b,'Звонок');
 SET LOCAL ROLE role_security;
 PERFORM my.resolve_unblock_request(r,e2,true);
 ASSERT (SELECT employee_id=e AND reviewer_id=e2 AND status='одобрена'
         FROM my.unblock_requests WHERE id=r);
 ASSERT (SELECT status='активна' FROM my.cards WHERE id=k);
 PERFORM * FROM my.get_card_blocking_history(k);
 SET LOCAL ROLE role_monitor;
 b:=my.block_card_by_system(k,'блокировка по инициативе банка');
 SET LOCAL ROLE role_portal;
 r:=my.submit_unblock_request(u,k,b);
 ASSERT (SELECT count(*) FROM my.get_client_requests(u,k))=3;
 SET LOCAL ROLE role_security;
 ASSERT (SELECT status='одобрена' AND reviewer_id IS NULL
         FROM my.unblock_requests WHERE id=r);
 ASSERT (SELECT status='снята' FROM my.blockings WHERE id=b);
 BEGIN
  PERFORM my.block_card_by_employee(e2,k,'другое',NULL);
  ASSERT false;
 EXCEPTION WHEN check_violation THEN NULL; END;
 FOREACH flag IN ARRAY ARRAY[true,false] LOOP
  b:=my.block_card_by_employee(e2,k,'другое','Проверка');
  SET LOCAL ROLE role_portal;
  r:=my.submit_unblock_request(u,k,b);
  SET LOCAL ROLE role_security;
  PERFORM my.release_blocking(b,flag);
  ASSERT (SELECT status=CASE WHEN flag THEN
   'завершена в связи с истечением срока блокировки' ELSE 'отклонена' END
   FROM my.unblock_requests WHERE id=r);
 END LOOP;
 PERFORM * FROM my.report_client_blockings();
 SET LOCAL ROLE role_analyst;
 PERFORM * FROM my.report_blocking_reasons(now()-interval '1 day',clock_timestamp());
 PERFORM * FROM my.report_staff_initiators();
 PERFORM * FROM my.report_card_risk();
 PERFORM * FROM my.report_initiator_requests();
 ASSERT (SELECT total_decisions=2 AND approved=1 AND rejected=1
  FROM my.report_reviewer_metrics(now()-interval '1 day',clock_timestamp())
  WHERE reviewer_id=e2);
 SET LOCAL ROLE role_auditor;
 ASSERT EXISTS(SELECT FROM my.audit_log WHERE record_id=k AND new_status='заблокирована');
 ASSERT NOT has_table_privilege('my.audit_log','DELETE');
 RAISE NOTICE 'OK: профиль, права, дубликат, решения, снятие, аналитика и аудит';
END $$;
ROLLBACK;
