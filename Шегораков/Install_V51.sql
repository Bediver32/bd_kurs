BEGIN;

-- Выполняется администратором в отдельной пустой базе course_v51.
DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY[
        'role_app_owner', 'role_support', 'role_security', 'role_analyst',
        'role_etl', 'role_cleanup', 'role_portal', 'role_monitor',
        'role_auditor'
    ]
    LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;
END;
$$;

REVOKE CONNECT, TEMPORARY ON DATABASE course_v51 FROM PUBLIC;
GRANT CONNECT ON DATABASE course_v51 TO role_app_owner, role_support,
    role_security, role_analyst, role_etl, role_cleanup, role_portal,
    role_monitor, role_auditor;
CREATE SCHEMA my AUTHORIZATION role_app_owner;
SET ROLE role_app_owner;
REVOKE ALL ON SCHEMA my FROM PUBLIC;
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

CREATE TABLE my.clients (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    surname text NOT NULL,
    "name" text NOT NULL,
    patronymic text NULL,
    login text NOT NULL,
    phone_number text NOT NULL,
    CONSTRAINT pk_clients PRIMARY KEY (id),
    CONSTRAINT uq_clients_login UNIQUE (login),
    CONSTRAINT uq_clients_phone UNIQUE (phone_number),
    CONSTRAINT chk_clients_surname_chars CHECK (
        TRIM(BOTH FROM surname) <> ''
        AND surname !~ '[#,%^:"?()_*\/\\]'),
    CONSTRAINT chk_clients_name_chars CHECK (
        TRIM(BOTH FROM name) <> ''
        AND name !~ '[#,%^:"?()_*\/\\]'),
    CONSTRAINT chk_clients_patronymic_chars CHECK (
        patronymic IS NULL
        OR (TRIM(BOTH FROM patronymic) <> ''
            AND patronymic !~ '[#,%^:"?()_*\/\\]')),
    CONSTRAINT chk_clients_login_format CHECK (
        login ~ '^[A-Za-z0-9_.-]{3,50}$'),
    CONSTRAINT chk_clients_phone_format CHECK (
        phone_number ~ '^\+7[0-9]{10}$')
);
 CREATE TABLE my.employees (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    surname text NOT NULL,
    "name" text NOT NULL,
    patronymic text NULL,
    "position" text NOT NULL,
    CONSTRAINT pk_employees PRIMARY KEY (id),
    CONSTRAINT chk_employees_surname_chars CHECK (
        TRIM(BOTH FROM surname) <> ''
        AND surname !~ '[#,%^:"?()_*\/\\]'),
    CONSTRAINT chk_employees_name_chars CHECK (
        TRIM(BOTH FROM name) <> ''
        AND name !~ '[#,%^:"?()_*\/\\]'),
    CONSTRAINT chk_employees_patronymic_chars CHECK (
        patronymic IS NULL
        OR (TRIM(BOTH FROM patronymic) <> ''
            AND patronymic !~ '[#,%^:"?()_*\/\\]')),
    CONSTRAINT chk_employees_position_chars CHECK (
        TRIM(BOTH FROM "position") <> '')
);
CREATE TABLE my.cards (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    card_number text NOT NULL,
    card_type text NULL,
    status text NOT NULL DEFAULT 'активна',
    issue_date date NULL,
    client_id uuid NOT NULL,
    CONSTRAINT pk_cards PRIMARY KEY (id),
    CONSTRAINT chk_cards_number_format CHECK (
        card_number ~ '^\*{12}[0-9]{4}$'),
    CONSTRAINT chk_cards_type_values CHECK (
        card_type IS NULL
        OR card_type ~ '^(Дебетовая|Кредитная)$'),
    CONSTRAINT chk_cards_status_values CHECK (
        status ~ '^(активна|заблокирована)$'),
    CONSTRAINT chk_cards_issue_date_not_future CHECK (
        issue_date IS NULL OR issue_date <= CURRENT_DATE),
    CONSTRAINT fk_cards_client FOREIGN KEY (client_id)
        REFERENCES my.clients(id) ON DELETE RESTRICT
);
CREATE INDEX idx_cards_client_id ON my.cards USING btree (client_id);
CREATE INDEX idx_cards_status ON my.cards USING btree (status);
 
CREATE TABLE my.blockings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    blocked_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    reason text NOT NULL,
    status text NOT NULL,
    unblocked_at timestamptz NULL,
    initiator text NOT NULL,
    "comment" text NULL,
    card_id uuid NOT NULL,
    employee_id uuid NULL,
    CONSTRAINT pk_blockings PRIMARY KEY (id),
    CONSTRAINT chk_blockings_blocked_at_not_future CHECK (
        blocked_at <= clock_timestamp()),
    CONSTRAINT chk_blockings_reason_values CHECK (
        reason ~ '^(утеря/кража карты|подозрительная операция|'
        'истечение срока действия карты|'
        'блокировка по инициативе банка|другое)$'),
    CONSTRAINT chk_blockings_status_values CHECK (
        status ~ '^(активна|снята)$'),
    CONSTRAINT chk_blockings_unblocked_at_consistency CHECK (
        (status = 'активна' AND unblocked_at IS NULL)
        OR (status = 'снята' AND unblocked_at IS NOT NULL
            AND unblocked_at >= blocked_at)),
    CONSTRAINT chk_blockings_initiator_values CHECK (
        initiator ~ '^(клиент|сотрудник банка|система)$'),
    CONSTRAINT chk_blockings_comment_not_blank CHECK (
        (reason <> 'другое' OR "comment" IS NOT NULL)
        AND ("comment" IS NULL OR btrim("comment") <> '')),
    CHECK (reason <> 'истечение срока действия карты'
        OR initiator = 'система'),
    CONSTRAINT chk_blockings_employee_matches_initiator CHECK (
        (initiator = 'сотрудник банка' AND employee_id IS NOT NULL)
        OR (initiator <> 'сотрудник банка' AND employee_id IS NULL)),
    CONSTRAINT fk_blockings_card FOREIGN KEY (card_id)
        REFERENCES my.cards(id) ON DELETE RESTRICT,
    CONSTRAINT fk_blockings_employee FOREIGN KEY (employee_id)
        REFERENCES my.employees(id) ON DELETE RESTRICT
);
CREATE INDEX idx_blockings_card_id ON my.blockings USING btree (card_id);
CREATE INDEX idx_blockings_status ON my.blockings USING btree (status);
CREATE INDEX idx_blockings_employee_id ON my.blockings USING btree (employee_id);
 
CREATE TABLE my.unblock_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    submitted_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    verification_method text NOT NULL,
    status text NOT NULL,
    blocking_id uuid NOT NULL,
    client_id uuid NULL,
    employee_id uuid NULL,
    processed_at timestamptz NULL,
    reviewer_id uuid NULL,
    CONSTRAINT pk_unblock_requests PRIMARY KEY (id),
    CONSTRAINT chk_unblock_requests_submitted_at_not_future CHECK (
        submitted_at <= clock_timestamp()),
    CONSTRAINT chk_unblock_requests_verification_method_not_blank CHECK (
        TRIM(BOTH FROM verification_method) <> ''),
    CONSTRAINT chk_unblock_requests_status_values CHECK (
        status ~ '^(в обработке|одобрена|отклонена|'
        'завершена в связи с истечением срока блокировки)$'),
    CONSTRAINT chk_unblock_requests_requester_present CHECK (
        client_id IS NOT NULL OR employee_id IS NOT NULL),
    CONSTRAINT chk_requests_processed CHECK (
        processed_at IS NULL OR (
            status <> 'в обработке'
            AND processed_at >= submitted_at
            AND processed_at <= clock_timestamp()
        )),
    CONSTRAINT chk_requests_reviewer CHECK (
        reviewer_id IS NULL OR (
            processed_at IS NOT NULL
            AND status IN ('одобрена', 'отклонена')
        )),
    CONSTRAINT fk_requests_reviewer FOREIGN KEY (reviewer_id)
        REFERENCES my.employees(id) ON DELETE RESTRICT,
    CONSTRAINT fk_unblock_requests_blocking FOREIGN KEY (blocking_id)
        REFERENCES my.blockings(id) ON DELETE RESTRICT,
    CONSTRAINT fk_unblock_requests_client FOREIGN KEY (client_id)
        REFERENCES my.clients(id) ON DELETE RESTRICT,
    CONSTRAINT fk_unblock_requests_employee FOREIGN KEY (employee_id)
        REFERENCES my.employees(id) ON DELETE RESTRICT
);
CREATE INDEX idx_unblock_requests_blocking_id ON my.unblock_requests USING btree (blocking_id);
CREATE INDEX idx_unblock_requests_client_id ON my.unblock_requests USING btree (client_id);
CREATE INDEX idx_unblock_requests_employee_id ON my.unblock_requests USING btree (employee_id);


CREATE INDEX idx_requests_reviewer ON my.unblock_requests (reviewer_id);
CREATE UNIQUE INDEX uq_active_blocking_per_card
    ON my.blockings (card_id) WHERE status = 'активна';
CREATE UNIQUE INDEX uq_pending_request_per_blocking
    ON my.unblock_requests (blocking_id) WHERE status = 'в обработке';
CREATE INDEX idx_requests_blocking_submitted
    ON my.unblock_requests (blocking_id, submitted_at);
CREATE INDEX idx_requests_processed_reviewer
    ON my.unblock_requests (processed_at, reviewer_id)
    WHERE reviewer_id IS NOT NULL;
-- Интерфейс личного кабинета

CREATE FUNCTION my.get_client_profile(p_client_id uuid)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT jsonb_build_object(
        'id', c.id,
        'full_name', concat_ws(' ', c.surname, c.name, c.patronymic),
        'login', c.login,
        'phone', c.phone_number,
        'cards', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', k.id, 'number', k.card_number, 'type', k.card_type,
                'status', k.status, 'issue_date', k.issue_date
            ) ORDER BY k.issue_date DESC NULLS LAST, k.id)
            FROM my.cards AS k WHERE k.client_id = c.id
        ), '[]'::jsonb)
    )
    FROM my.clients AS c WHERE c.id = p_client_id;
$$;

CREATE FUNCTION my.get_active_blocking(p_client_id uuid, p_card_id uuid)
RETURNS TABLE (
    blocking_id uuid, blocked_at timestamptz, reason text,
    pending_request_id uuid
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT b.id, b.blocked_at, b.reason, r.id
    FROM my.cards AS c
    JOIN my.blockings AS b ON b.card_id = c.id
    LEFT JOIN my.unblock_requests AS r
        ON r.blocking_id = b.id AND r.status = 'в обработке'
    WHERE c.client_id = p_client_id AND c.id = p_card_id
      AND b.status = 'активна';
$$;

CREATE FUNCTION my.get_client_requests(p_client_id uuid, p_card_id uuid)
RETURNS TABLE (
    request_id uuid, submitted_at timestamptz, status text,
    processed_at timestamptz, reason text
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT r.id, r.submitted_at, r.status, r.processed_at, b.reason
    FROM my.cards AS c
    JOIN my.blockings AS b ON b.card_id = c.id
    JOIN my.unblock_requests AS r ON r.blocking_id = b.id
    WHERE c.client_id = p_client_id AND c.id = p_card_id
    ORDER BY r.submitted_at DESC, r.id;
$$;

-- Создание блокировки

CREATE FUNCTION my.create_blocking(
    p_card_id uuid, p_reason text, p_initiator text,
    p_client_id uuid, p_employee_id uuid, p_comment text
)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_card_status text;
    v_id uuid;
BEGIN
    SELECT c.status INTO v_card_status
    FROM my.cards AS c
    WHERE c.id = p_card_id
      AND (p_initiator <> 'клиент' OR c.client_id = p_client_id)
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Карта недоступна';
    END IF;
    IF v_card_status <> 'активна' THEN
        RAISE EXCEPTION 'У карты уже есть активная блокировка';
    END IF;

    INSERT INTO my.blockings (
        card_id, reason, status, initiator, employee_id, comment, blocked_at
    )
    VALUES (
        p_card_id, p_reason, 'активна', p_initiator,
        p_employee_id, p_comment, clock_timestamp()
    )
    RETURNING id INTO v_id;
    UPDATE my.cards SET status = 'заблокирована' WHERE id = p_card_id;
    RETURN v_id;
END;
$$;

CREATE FUNCTION my.block_own_card(p_client_id uuid, p_card_id uuid)
RETURNS uuid
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT my.create_blocking(
        p_card_id, 'утеря/кража карты', 'клиент',
        p_client_id, NULL, NULL
    );
$$;

CREATE FUNCTION my.block_card_by_employee(
    p_employee_id uuid, p_card_id uuid, p_reason text, p_comment text
)
RETURNS uuid
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT my.create_blocking(
        p_card_id, p_reason, 'сотрудник банка', NULL, p_employee_id, p_comment
    );
$$;

CREATE FUNCTION my.block_card_by_system(p_card_id uuid, p_reason text)
RETURNS uuid
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT my.create_blocking(
        p_card_id, p_reason, 'система', NULL, NULL, NULL
    );
$$;

-- Общая операция снятия блокировки. Карта уже заблокирована FOR UPDATE.

CREATE FUNCTION my.finish_blocking(
    p_card_id uuid, p_blocking_id uuid, p_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    UPDATE my.blockings SET status = 'снята', unblocked_at = p_at
    WHERE id = p_blocking_id AND card_id = p_card_id AND status = 'активна';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Блокировка уже снята';
    END IF;
    UPDATE my.cards SET status = 'активна' WHERE id = p_card_id;
END;
$$;

-- Регистрация заявки

CREATE FUNCTION my.register_request(
    p_card_id uuid, p_blocking_id uuid, p_client_id uuid,
    p_employee_id uuid, p_method text
)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_now timestamptz;
    v_reason text;

    v_request_id uuid;
BEGIN
    PERFORM 1 FROM my.cards AS c
    WHERE c.id = p_card_id
      AND (p_client_id IS NULL OR c.client_id = p_client_id)
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Карта недоступна';
    END IF;

    SELECT b.reason INTO v_reason FROM my.blockings AS b
    WHERE b.card_id = p_card_id AND b.id = p_blocking_id
      AND b.status = 'активна';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Указанная блокировка неактивна';
    END IF;
    IF EXISTS (
        SELECT 1 FROM my.unblock_requests AS r
        WHERE r.blocking_id = p_blocking_id AND r.status = 'в обработке'
    ) THEN
        RAISE EXCEPTION 'Уже есть заявка в обработке';
    END IF;

    v_now := clock_timestamp();










    INSERT INTO my.unblock_requests (
        blocking_id, client_id, employee_id, verification_method,
        status, submitted_at
    )
    VALUES (
        p_blocking_id, p_client_id, p_employee_id, p_method,
        'в обработке', v_now
    )
    RETURNING id INTO v_request_id;

    IF p_client_id IS NOT NULL AND v_reason IN (
        'истечение срока действия карты', 'блокировка по инициативе банка'
    ) THEN
        UPDATE my.unblock_requests SET status = 'одобрена', processed_at = v_now
        WHERE id = v_request_id;
        PERFORM my.finish_blocking(p_card_id, p_blocking_id, v_now);
    END IF;
    RETURN v_request_id;
END;
$$;

CREATE FUNCTION my.submit_unblock_request(
    p_client_id uuid, p_card_id uuid, p_blocking_id uuid
)
RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF p_client_id IS NULL THEN
        RAISE EXCEPTION 'Требуется идентификатор клиента';
    END IF;
    RETURN my.register_request(
        p_card_id, p_blocking_id, p_client_id, NULL, 'Авторизация в приложении'
    );
END;
$$;

CREATE FUNCTION my.submit_support_request(
    p_employee_id uuid, p_card_id uuid, p_blocking_id uuid, p_method text
)
RETURNS uuid
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT my.register_request(
        p_card_id, p_blocking_id, NULL, p_employee_id, p_method
    );
$$;

-- Очередь и рассмотрение заявок

CREATE FUNCTION my.get_pending_requests(p_limit integer DEFAULT 100)
RETURNS TABLE (
    request_id uuid, card_id uuid, card_number text, reason text,
    submitted_at timestamptz, verification_method text
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT r.id, c.id, c.card_number, b.reason,
           r.submitted_at, r.verification_method
    FROM my.unblock_requests AS r
    JOIN my.blockings AS b ON b.id = r.blocking_id
    JOIN my.cards AS c ON c.id = b.card_id
    WHERE r.status = 'в обработке' AND b.status = 'активна'
    ORDER BY r.submitted_at, r.id
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 500);
$$;

CREATE FUNCTION my.resolve_unblock_request(
    p_request_id uuid, p_reviewer_id uuid, p_approve boolean
)
RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_card_id uuid;
    v_blocking_id uuid;
    v_now timestamptz;
    v_result text;
BEGIN
    IF p_reviewer_id IS NULL OR p_approve IS NULL THEN
        RAISE EXCEPTION 'Нужны сотрудник и решение';
    END IF;
    SELECT b.card_id, b.id INTO v_card_id, v_blocking_id
    FROM my.unblock_requests AS r
    JOIN my.blockings AS b ON b.id = r.blocking_id
    WHERE r.id = p_request_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заявка не найдена';
    END IF;

    PERFORM 1 FROM my.cards WHERE id = v_card_id FOR UPDATE;
    v_now := clock_timestamp();
    v_result := CASE WHEN p_approve THEN 'одобрена' ELSE 'отклонена' END;
    UPDATE my.unblock_requests
    SET status = v_result, reviewer_id = p_reviewer_id, processed_at = v_now
    WHERE id = p_request_id AND status = 'в обработке';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Решение по заявке уже принято';
    END IF;
    IF p_approve THEN
        PERFORM my.finish_blocking(v_card_id, v_blocking_id, v_now);
    END IF;
    RETURN v_result;
END;
$$;

CREATE FUNCTION my.release_blocking(p_blocking_id uuid, p_expired boolean)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_card_id uuid;
    v_now timestamptz;
BEGIN
    IF p_expired IS NULL THEN
        RAISE EXCEPTION 'Укажите, истёк ли срок блокировки';
    END IF;
    SELECT card_id INTO v_card_id FROM my.blockings WHERE id = p_blocking_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Блокировка не найдена';
    END IF;
    PERFORM 1 FROM my.cards WHERE id = v_card_id FOR UPDATE;
    v_now := clock_timestamp();
    PERFORM my.finish_blocking(v_card_id, p_blocking_id, v_now);
    UPDATE my.unblock_requests
    SET status = CASE WHEN p_expired THEN
        'завершена в связи с истечением срока блокировки'
        ELSE 'отклонена' END,
        processed_at = v_now
    WHERE blocking_id = p_blocking_id AND status = 'в обработке';
END;
$$;
CREATE FUNCTION my.get_card_blocking_history(p_card_id UUID)
RETURNS TABLE (
    blocked_at              TIMESTAMPTZ,
    reason                  TEXT,
    blocking_status         TEXT,
    unblocked_at            TIMESTAMPTZ,
    initiator               TEXT,
    unblock_request_status  TEXT,
    verification_method     TEXT
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    -- 1) карта должна существовать
    IF NOT EXISTS (SELECT 1 FROM my.cards c WHERE c.id = p_card_id) THEN
        RAISE EXCEPTION 'Card not found';
    END IF;

    -- 2) учитываются только активные карты; LEFT JOIN сохраняет блокировки без запросов
    RETURN QUERY
    SELECT b.blocked_at,
           b.reason,
           b.status,
           b.unblocked_at,
           b.initiator,
           ur.status,
           ur.verification_method
    FROM my.cards c
    JOIN my.blockings b             ON b.card_id = c.id
    LEFT JOIN my.unblock_requests ur ON ur.blocking_id = b.id
    WHERE c.id = p_card_id
      AND c.status = 'активна'
    ORDER BY b.blocked_at DESC, b.id, ur.submitted_at DESC, ur.id;
END;
$$;
CREATE FUNCTION my.report_client_blockings()
RETURNS TABLE (
    client_fio text, total_blockings bigint,
    active_blockings bigint, unique_cards bigint
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT concat_ws(' ', c.surname, c.name, c.patronymic), count(b.id),
           count(*) FILTER (WHERE b.status = 'активна'),
           count(DISTINCT b.card_id)
    FROM my.clients AS c
    JOIN my.cards AS k ON k.client_id = c.id
    JOIN my.blockings AS b ON b.card_id = k.id
    GROUP BY c.id
    HAVING count(b.id) > 2
    ORDER BY count(b.id) DESC, c.surname, c.name, c.id;
$$;

CREATE FUNCTION my.report_staff_initiators()
RETURNS TABLE (
    employee_fio text, employee_position text,
    initiated_blockings bigint, removed_blockings bigint
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT concat_ws(' ', e.surname, e.name, e.patronymic), e.position,
           count(b.id), count(*) FILTER (WHERE b.status = 'снята')
    FROM my.employees AS e
    JOIN my.blockings AS b ON b.employee_id = e.id
    GROUP BY e.id
    HAVING count(b.id) > (
        SELECT avg(t.cnt)
        FROM (
            SELECT count(*) AS cnt FROM my.blockings AS x
            WHERE x.employee_id IS NOT NULL
            GROUP BY x.employee_id
        ) AS t
        WHERE e.id IS NOT NULL
    )
    AND count(*) FILTER (WHERE b.status = 'снята') >= 1
    ORDER BY count(b.id) DESC, e.surname, e.name, e.id;
$$;

CREATE FUNCTION my.report_card_risk()
RETURNS TABLE (
    card_number text, status text, total_blockings bigint,
    rank_by_blockings bigint, diff_from_max bigint,
    last_blocked_at timestamptz, risk_level text
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    WITH ranked AS (
        SELECT b.card_id, b.blocked_at,
               row_number() OVER (
                   PARTITION BY b.card_id ORDER BY b.blocked_at DESC, b.id
               ) AS rn
        FROM my.blockings AS b
    ), stats AS (
        SELECT c.id, c.card_number, c.status, count(b.id) AS total
        FROM my.cards AS c
        JOIN my.blockings AS b ON b.card_id = c.id
        GROUP BY c.id
    )
    SELECT s.card_number, s.status, s.total,
           dense_rank() OVER (ORDER BY s.total DESC),
           s.total - max(s.total) OVER (), r.blocked_at,
           CASE WHEN s.total > 5 THEN 'Critical'
                WHEN s.total >= 3 THEN 'High'
                ELSE 'Medium' END
    FROM stats AS s
    JOIN ranked AS r ON r.card_id = s.id AND r.rn = 1
    ORDER BY s.total DESC, s.card_number, s.id;
$$;

CREATE FUNCTION my.report_initiator_requests()
RETURNS TABLE (
    employee_fio text, employee_position text, total_requests bigint,
    approved_requests bigint, rejected_requests bigint,
    avg_age_days numeric, approved_percent numeric, effectiveness text
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    WITH filtered AS (
        SELECT e.id AS employee_id,
               concat_ws(' ', e.surname, e.name, e.patronymic) AS fio,
               e.position, r.id AS request_id, r.status, r.submitted_at
        FROM my.employees AS e
        JOIN my.blockings AS b ON b.employee_id = e.id
        LEFT JOIN my.unblock_requests AS r ON r.blocking_id = b.id
        WHERE b.blocked_at >= current_timestamp - interval '3 months'
    ), aggregated AS (
        SELECT f.employee_id, f.fio, f.position,
               count(f.request_id) AS total,
               count(*) FILTER (WHERE f.status = 'одобрена') AS approved,
               count(*) FILTER (WHERE f.status = 'отклонена') AS rejected,
               avg(extract(epoch FROM (current_timestamp - f.submitted_at))
                   / 86400.0) FILTER (
                       WHERE f.status IN ('одобрена', 'отклонена')
                   ) AS age_days,
               100.0 * count(*) FILTER (WHERE f.status = 'одобрена')
                   / nullif(count(f.request_id), 0) AS pct
        FROM filtered AS f
        GROUP BY f.employee_id, f.fio, f.position
    )
    SELECT a.fio, a.position, a.total, a.approved, a.rejected,
           round(a.age_days, 1), round(a.pct, 1),
           CASE WHEN a.pct > 80 THEN 'High'
                WHEN a.pct >= 50 THEN 'Medium'
                ELSE 'Low' END
    FROM aggregated AS a
    ORDER BY a.pct DESC NULLS LAST, a.fio, a.employee_id;
$$;

CREATE FUNCTION my.report_reviewer_metrics(
    p_from timestamptz, p_to timestamptz
)
RETURNS TABLE (
    reviewer_id uuid, employee_position text,
    total_decisions bigint, approved bigint, rejected bigint,
    approved_percent numeric, avg_processing_hours numeric
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT e.id, e.position, count(*),
           count(*) FILTER (WHERE r.status = 'одобрена'),
           count(*) FILTER (WHERE r.status = 'отклонена'),
           round(100.0 * count(*) FILTER (WHERE r.status = 'одобрена')
                 / count(*), 1),
           round(avg(extract(epoch FROM (r.processed_at - r.submitted_at))
                     / 3600.0), 2)
    FROM my.unblock_requests AS r
    JOIN my.employees AS e ON e.id = r.reviewer_id
    WHERE r.processed_at >= p_from AND r.processed_at < p_to
    GROUP BY e.id
    ORDER BY count(*) DESC, e.id;
$$;

CREATE FUNCTION my.report_blocking_reasons(
    p_from timestamptz, p_to timestamptz
)
RETURNS TABLE (
    reason text, total_blockings bigint, active_blockings bigint,
    removed_blockings bigint, avg_removed_hours numeric
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT b.reason, count(*),
           count(*) FILTER (WHERE b.status = 'активна'),
           count(*) FILTER (WHERE b.status = 'снята'),
           round(avg(extract(epoch FROM (b.unblocked_at - b.blocked_at))
                     / 3600.0), 2)
    FROM my.blockings AS b
    WHERE b.blocked_at >= p_from AND b.blocked_at < p_to
    GROUP BY b.reason
    ORDER BY count(*) DESC, b.reason;
$$;
CREATE TABLE my.audit_log (
    log_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name text NOT NULL,
    action_type text NOT NULL
        CHECK (action_type IN ('INSERT', 'UPDATE', 'DELETE')),
    record_id uuid NOT NULL,
    old_status text,
    new_status text,
    changed_by name NOT NULL DEFAULT session_user,
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX idx_audit_record
    ON my.audit_log (table_name, record_id);
CREATE INDEX idx_audit_changed_at ON my.audit_log (changed_at);

CREATE FUNCTION my.audit_entity_write()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    INSERT INTO my.audit_log (
        table_name, action_type, record_id, old_status, new_status
    )
    VALUES (
        TG_TABLE_NAME, TG_OP,
        CASE WHEN TG_OP = 'DELETE' THEN OLD.id ELSE NEW.id END,
        to_jsonb(OLD) ->> 'status', to_jsonb(NEW) ->> 'status'
    );
    RETURN NULL;
END;
$$;

CREATE TRIGGER audit_clients
AFTER INSERT OR UPDATE OR DELETE ON my.clients
FOR EACH ROW EXECUTE FUNCTION my.audit_entity_write();
CREATE TRIGGER audit_employees
AFTER INSERT OR UPDATE OR DELETE ON my.employees
FOR EACH ROW EXECUTE FUNCTION my.audit_entity_write();
CREATE TRIGGER audit_cards
AFTER INSERT OR UPDATE OR DELETE ON my.cards
FOR EACH ROW EXECUTE FUNCTION my.audit_entity_write();
CREATE TRIGGER audit_blockings
AFTER INSERT OR UPDATE OR DELETE ON my.blockings
FOR EACH ROW EXECUTE FUNCTION my.audit_entity_write();
CREATE TRIGGER audit_requests
AFTER INSERT OR UPDATE OR DELETE ON my.unblock_requests
FOR EACH ROW EXECUTE FUNCTION my.audit_entity_write();
REVOKE ALL ON ALL TABLES IN SCHEMA my FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA my FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA my FROM PUBLIC;

GRANT USAGE ON SCHEMA my TO role_support, role_security,
    role_analyst, role_etl, role_cleanup, role_portal,
    role_monitor, role_auditor;

GRANT SELECT (id, surname, name, patronymic, phone_number)
    ON my.clients TO role_support;
GRANT SELECT ON my.cards TO role_support;
GRANT SELECT (id, card_id, blocked_at, reason, status, unblocked_at)
    ON my.blockings TO role_support;
GRANT SELECT (id, blocking_id, status, submitted_at, processed_at)
    ON my.unblock_requests TO role_support;
GRANT EXECUTE ON FUNCTION my.submit_support_request(uuid, uuid, uuid, text)
    TO role_support;
GRANT EXECUTE ON FUNCTION my.get_card_blocking_history(uuid)
    TO role_support, role_security;

GRANT SELECT (id, surname, name, patronymic, phone_number)
    ON my.clients TO role_security;
GRANT SELECT ON my.employees, my.cards, my.blockings, my.unblock_requests
    TO role_security;
GRANT EXECUTE ON FUNCTION my.get_pending_requests(integer),
    my.block_card_by_employee(uuid, uuid, text, text),
    my.resolve_unblock_request(uuid, uuid, boolean),
    my.release_blocking(uuid, boolean),
    my.report_client_blockings()
    TO role_security;

GRANT EXECUTE ON FUNCTION my.report_staff_initiators(),
    my.report_card_risk(), my.report_initiator_requests(),
    my.report_reviewer_metrics(timestamptz, timestamptz),
    my.report_blocking_reasons(timestamptz, timestamptz)
    TO role_analyst;

GRANT INSERT ON my.clients, my.employees TO role_etl;
GRANT INSERT (id, card_number, card_type, issue_date, client_id)
    ON my.cards TO role_etl;
GRANT TRUNCATE ON my.clients, my.employees, my.cards,
    my.blockings, my.unblock_requests TO role_cleanup;

GRANT EXECUTE ON FUNCTION my.get_client_profile(uuid),
    my.get_active_blocking(uuid, uuid), my.get_client_requests(uuid, uuid),
    my.block_own_card(uuid, uuid), my.submit_unblock_request(uuid, uuid, uuid)
    TO role_portal;
GRANT EXECUTE ON FUNCTION my.block_card_by_system(uuid, text)
    TO role_monitor;
GRANT SELECT ON my.audit_log TO role_auditor;

RESET ROLE;
COMMIT;
