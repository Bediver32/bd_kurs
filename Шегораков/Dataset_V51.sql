-- Синтетическая выборка для пустой учебной базы после Install_V51.sql.
BEGIN;
SET LOCAL plpgsql.check_asserts=on;
DO $$
DECLARE
 u uuid; e uuid; k uuid; b uuid; r uuid; i integer;
BEGIN
 ASSERT NOT EXISTS(SELECT FROM my.clients);
 ASSERT NOT EXISTS(SELECT FROM my.employees);
 INSERT INTO my.clients(surname,name,login,phone_number)
 SELECT 'Клиент','Пример','example_'||n,'+70000000'||lpad(n::text,3,'0')
 FROM generate_series(1,50) n;
 INSERT INTO my.employees(surname,name,position)
 SELECT 'Сотрудник','Пример','Оператор '||n FROM generate_series(1,15) n;
 FOR i IN 1..100 LOOP
  SELECT id INTO u FROM my.clients WHERE login='example_'||(1+(i-1)%50);
  SELECT id INTO e FROM my.employees WHERE position='Оператор '||(1+(i-1)%15);
  INSERT INTO my.cards(client_id,issue_date,card_number,card_type)
  VALUES(u,current_date-100,repeat('*',12)||(1000+i)::text,'Дебетовая')
  RETURNING id INTO k;
  IF i<=74 THEN
   b:=my.block_own_card(u,k);
   IF i<=54 THEN
    r:=my.submit_unblock_request(u,k,b);
    IF i<=49 THEN
     PERFORM my.resolve_unblock_request(r,e,true);
    END IF;
   END IF;
  END IF;
 END LOOP;
 ASSERT (SELECT count(*) FROM my.clients)=50;
 ASSERT (SELECT count(*) FROM my.employees)=15;
 ASSERT (SELECT count(*) FROM my.cards)=100;
 ASSERT (SELECT count(*) FROM my.blockings)=74;
 ASSERT (SELECT count(*) FROM my.unblock_requests)=54;
 ASSERT (SELECT count(*) FROM my.cards WHERE status='заблокирована')=25;
 ASSERT NOT EXISTS(SELECT FROM my.clients u WHERE NOT EXISTS
  (SELECT FROM my.cards k WHERE k.client_id=u.id));
 ASSERT NOT EXISTS(SELECT FROM my.cards k WHERE (k.status='заблокирована') <>
  EXISTS(SELECT FROM my.blockings b WHERE b.card_id=k.id AND b.status='активна'));
 ASSERT NOT EXISTS(SELECT FROM my.unblock_requests r
  JOIN my.blockings b ON b.id=r.blocking_id JOIN my.cards k ON k.id=b.card_id
  WHERE r.client_id IS DISTINCT FROM k.client_id OR r.submitted_at<b.blocked_at
  OR b.unblocked_at<r.submitted_at OR b.blocked_at::date<k.issue_date);
END $$;
SELECT status,count(*) FROM my.cards GROUP BY status;
SELECT status,count(*) FROM my.unblock_requests GROUP BY status;
ROLLBACK;
