-- =====================================================================
-- FleetManager
-- V009__funcoes_postgresql.sql
--
-- Criação das 29 funções de apoio aos triggers do banco de dados.
-- Os triggers correspondentes serão criados separadamente na V010.
--
-- Pré-requisito: migrations V001 a V008 aplicadas.
-- =====================================================================

-- ---------------------------------------------------------------------
-- MÓDULO 1 — USUÁRIOS E SEGURANÇA
-- ---------------------------------------------------------------------

-- Função: fn_refresh_token_validar_validade
CREATE OR REPLACE FUNCTION public.fn_refresh_token_validar_validade()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_sessao_expira_em TIMESTAMPTZ;
BEGIN
    -- Busca e bloqueia a sessão para evitar condições de corrida
    -- entre a criação/atualização do token e a alteração da sessão.
    SELECT su.expira_em
    INTO v_sessao_expira_em
    FROM sessao_usuario su
    WHERE su.id = NEW.sessao_usuario_id
        FOR UPDATE;

    -- Confirma a existência da sessão.
    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Sessão % não encontrada.',
            NEW.sessao_usuario_id
            USING ERRCODE = '23503';
    END IF;

    -- O Refresh Token não pode expirar depois da sessão.
    IF NEW.expira_em > v_sessao_expira_em THEN
        RAISE EXCEPTION
            'A expiração do Refresh Token (%) não pode ser posterior à expiração da sessão (%).',
            NEW.expira_em,
            v_sessao_expira_em
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- Função: fn_refresh_token_validar_cadeia
CREATE OR REPLACE FUNCTION public.fn_refresh_token_validar_cadeia()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_ciclo_detectado BOOLEAN;
BEGIN
    -- O vínculo do token com sua sessão é imutável.
    IF NEW.sessao_usuario_id IS DISTINCT FROM OLD.sessao_usuario_id THEN
        RAISE EXCEPTION
            'A sessão vinculada a um Refresh Token não pode ser alterada.'
            USING ERRCODE = '23514';
    END IF;

    -- A sucessão já estabelecida não pode ser modificada ou removida.
    IF OLD.substituido_por_id IS NOT NULL
        AND NEW.substituido_por_id IS DISTINCT FROM OLD.substituido_por_id
    THEN
        RAISE EXCEPTION
            'A sucessão de um Refresh Token já estabelecida não pode ser alterada.'
            USING ERRCODE = '23514';
    END IF;

    -- Se a sucessão não mudou, não há validação adicional.
    IF NEW.substituido_por_id IS NOT DISTINCT FROM OLD.substituido_por_id THEN
        RETURN NEW;
    END IF;

    -- Remover um sucessor ainda não estabelecido não cria ciclo.
    IF NEW.substituido_por_id IS NULL THEN
        RETURN NEW;
    END IF;

    -- Serializa alterações na cadeia de tokens da mesma sessão.
    PERFORM 1
    FROM sessao_usuario su
    WHERE su.id = NEW.sessao_usuario_id
        FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Sessão % não encontrada.',
            NEW.sessao_usuario_id
            USING ERRCODE = '23503';
    END IF;

    -- Percorre a cadeia a partir do sucessor informado.
    WITH RECURSIVE cadeia(id) AS (
        SELECT NEW.substituido_por_id

        UNION

        SELECT h.substituido_por_id
        FROM historico_refresh_token h
                 INNER JOIN cadeia c
                            ON h.id = c.id
        WHERE h.substituido_por_id IS NOT NULL
    )
    SELECT EXISTS (
        SELECT 1
        FROM cadeia
        WHERE id = NEW.id
    )
    INTO v_ciclo_detectado;

    IF v_ciclo_detectado THEN
        RAISE EXCEPTION
            'A alteração do Refresh Token % criaria um ciclo na cadeia de sucessão.',
            NEW.id
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- Função: fn_refresh_token_proteger_exclusao
CREATE OR REPLACE FUNCTION public.fn_refresh_token_proteger_exclusao()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    RAISE EXCEPTION
        'A exclusão física de Refresh Tokens não é permitida. Token: %.',
        OLD.id
        USING ERRCODE = '23514';

    RETURN OLD;
END;
$function$;

-- Função: fn_sessao_validar_expiracao_tokens
CREATE OR REPLACE FUNCTION public.fn_sessao_validar_expiracao_tokens()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_token_expira_em TIMESTAMPTZ;
BEGIN
    -- Não há necessidade de validar se a expiração não foi alterada.
    IF NEW.expira_em IS NOT DISTINCT FROM OLD.expira_em THEN
        RETURN NEW;
    END IF;

    -- Busca a maior expiração entre os Refresh Tokens vinculados.
    SELECT MAX(hrt.expira_em)
    INTO v_token_expira_em
    FROM historico_refresh_token hrt
    WHERE hrt.sessao_usuario_id = NEW.id
      AND hrt.utilizado_em IS NULL
      AND hrt.revogado_em IS NULL;

    IF v_token_expira_em IS NOT NULL
        AND NEW.expira_em < v_token_expira_em THEN
        RAISE EXCEPTION
            'A expiração da sessão (%) não pode ser anterior à expiração do Refresh Token ativo (%).',
            NEW.expira_em,
            v_token_expira_em
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- Função: fn_usuario_email_validar_principal
CREATE OR REPLACE FUNCTION public.fn_usuario_email_validar_principal()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_usuario_id UUID;
    v_usuario_id_anterior UUID;
    v_usuario_id_novo UUID;
    v_quantidade_principais INTEGER;
BEGIN
    -- Identifica os usuários afetados conforme a tabela e a operação.
    IF TG_TABLE_NAME = 'usuario' THEN
        v_usuario_id := NEW.id;

    ELSIF TG_TABLE_NAME = 'usuario_email' THEN

        IF TG_OP IN ('UPDATE', 'DELETE') THEN
            v_usuario_id_anterior := OLD.usuario_id;
        END IF;

        IF TG_OP IN ('INSERT', 'UPDATE') THEN
            v_usuario_id_novo := NEW.usuario_id;
        END IF;

    ELSE
        RAISE EXCEPTION
            'Tabela não suportada pela validação de e-mail principal: %',
            TG_TABLE_NAME;
    END IF;

    -- Valida o usuário anterior, quando aplicável.
    IF v_usuario_id_anterior IS NOT NULL THEN

        IF EXISTS (
            SELECT 1
            FROM usuario
            WHERE id = v_usuario_id_anterior
        ) THEN
            SELECT COUNT(*)
            INTO v_quantidade_principais
            FROM usuario_email
            WHERE usuario_id = v_usuario_id_anterior
              AND tipo = 'PRINCIPAL';

            IF v_quantidade_principais <> 1 THEN
                RAISE EXCEPTION
                    'O usuário % deve possuir exatamente um e-mail PRINCIPAL. Quantidade encontrada: %.',
                    v_usuario_id_anterior,
                    v_quantidade_principais
                    USING ERRCODE = '23514';
            END IF;
        END IF;

    END IF;

    -- Valida o usuário novo ou criado, quando aplicável.
    IF v_usuario_id_novo IS NOT NULL
        AND v_usuario_id_novo IS DISTINCT FROM v_usuario_id_anterior
    THEN

        IF EXISTS (
            SELECT 1
            FROM usuario
            WHERE id = v_usuario_id_novo
        ) THEN
            SELECT COUNT(*)
            INTO v_quantidade_principais
            FROM usuario_email
            WHERE usuario_id = v_usuario_id_novo
              AND tipo = 'PRINCIPAL';

            IF v_quantidade_principais <> 1 THEN
                RAISE EXCEPTION
                    'O usuário % deve possuir exatamente um e-mail PRINCIPAL. Quantidade encontrada: %.',
                    v_usuario_id_novo,
                    v_quantidade_principais
                    USING ERRCODE = '23514';
            END IF;
        END IF;

    END IF;

    -- Valida também o usuário quando a função é disparada
    -- pela criação de um registro em usuario.
    IF v_usuario_id IS NOT NULL THEN

        SELECT COUNT(*)
        INTO v_quantidade_principais
        FROM usuario_email
        WHERE usuario_id = v_usuario_id
          AND tipo = 'PRINCIPAL';

        IF v_quantidade_principais <> 1 THEN
            RAISE EXCEPTION
                'O usuário % deve possuir exatamente um e-mail PRINCIPAL. Quantidade encontrada: %.',
                v_usuario_id,
                v_quantidade_principais
                USING ERRCODE = '23514';
        END IF;

    END IF;

    RETURN NULL;
END;
$function$;

-- Função: fn_usuario_seguranca_validar_existencia
CREATE OR REPLACE FUNCTION public.fn_usuario_seguranca_validar_existencia()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM usuario_seguranca us
        WHERE us.usuario_id = NEW.id
    ) THEN
        RAISE EXCEPTION
            'O usuário % deve possuir um registro correspondente em usuario_seguranca.',
            NEW.id
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- Função: fn_usuario_seguranca_proteger_exclusao
CREATE OR REPLACE FUNCTION public.fn_usuario_seguranca_proteger_exclusao()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM usuario u
        WHERE u.id = OLD.usuario_id
    ) THEN
        RAISE EXCEPTION
            'Não é permitido excluir o registro de segurança enquanto o usuário % existir.',
            OLD.usuario_id
            USING ERRCODE = '23514';
    END IF;

    RETURN OLD;
END;
$function$;

-- Função: fn_historico_login_proteger
CREATE OR REPLACE FUNCTION public.fn_historico_login_proteger()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    RAISE EXCEPTION
        'O histórico de login é imutável. Não é permitido alterar ou excluir registros existentes.'
        USING ERRCODE = '23514';

    RETURN NULL;
END;
$function$;

-- Função: fn_token_recuperacao_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_token_recuperacao_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Não é permitido excluir fisicamente um token de recuperação de senha.'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.usuario_id IS DISTINCT FROM OLD.usuario_id
        OR NEW.token_hash IS DISTINCT FROM OLD.token_hash
        OR NEW.criado_em IS DISTINCT FROM OLD.criado_em
        OR NEW.expira_em IS DISTINCT FROM OLD.expira_em THEN
        RAISE EXCEPTION
            'Os dados de identificação e emissão do token de recuperação são imutáveis.'
            USING ERRCODE = '23514';
    END IF;

    IF (OLD.utilizado_em IS NOT NULL
        AND NEW.utilizado_em IS DISTINCT FROM OLD.utilizado_em)
        OR
       (OLD.revogado_em IS NOT NULL
           AND NEW.revogado_em IS DISTINCT FROM OLD.revogado_em) THEN
        RAISE EXCEPTION
            'Os campos de ciclo de vida do token não podem ser alterados após o preenchimento.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- Função: fn_token_verificacao_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_token_verificacao_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Não é permitido excluir fisicamente um token de verificação de e-mail.'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.usuario_id IS DISTINCT FROM OLD.usuario_id
        OR NEW.token_hash IS DISTINCT FROM OLD.token_hash
        OR NEW.email_destino IS DISTINCT FROM OLD.email_destino
        OR NEW.finalidade IS DISTINCT FROM OLD.finalidade
        OR NEW.criado_em IS DISTINCT FROM OLD.criado_em
        OR NEW.expira_em IS DISTINCT FROM OLD.expira_em THEN
        RAISE EXCEPTION
            'Os dados de identificação e emissão do token de verificação são imutáveis.'
            USING ERRCODE = '23514';
    END IF;

    IF (OLD.utilizado_em IS NOT NULL
        AND NEW.utilizado_em IS DISTINCT FROM OLD.utilizado_em)
        OR
       (OLD.revogado_em IS NOT NULL
           AND NEW.revogado_em IS DISTINCT FROM OLD.revogado_em) THEN
        RAISE EXCEPTION
            'Os campos de ciclo de vida do token não podem ser alterados após o preenchimento.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------
-- MÓDULO 2 — EMPRESAS E VÍNCULOS
-- ---------------------------------------------------------------------

-- Função: fn_empresa_auditar_alteracoes_cadastrais
CREATE OR REPLACE FUNCTION public.fn_empresa_auditar_alteracoes_cadastrais()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_campo TEXT;
    v_valor_anterior TEXT;
    v_valor_novo TEXT;
    v_alterado_por UUID;

    v_campos_auditaveis TEXT[] := ARRAY[
        'nome',
        'descricao',
        'email_contato',
        'telefone',
        'logo_key'
        ];
BEGIN
    v_alterado_por :=
            NULLIF(
                    current_setting('fleetmanager.usuario_id', TRUE),
                    ''
            )::UUID;

    IF v_alterado_por IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.usuario_id é obrigatório para auditar alterações cadastrais da empresa.'
            USING ERRCODE = '23514';
    END IF;

    FOREACH v_campo IN ARRAY v_campos_auditaveis
        LOOP
            v_valor_anterior := TO_JSONB(OLD) ->> v_campo;
            v_valor_novo := TO_JSONB(NEW) ->> v_campo;

            IF v_valor_anterior IS DISTINCT FROM v_valor_novo THEN
                INSERT INTO historico_empresa (
                    id,
                    empresa_id,
                    campo_alterado,
                    valor_anterior,
                    valor_novo,
                    alterado_por
                )
                VALUES (
                           gen_random_uuid(),
                           NEW.id,
                           UPPER(v_campo),
                           v_valor_anterior,
                           v_valor_novo,
                           v_alterado_por
                       );
            END IF;
        END LOOP;

    RETURN NEW;
END;
$function$;

-- Função: fn_empresa_auditar_bloqueio
CREATE OR REPLACE FUNCTION public.fn_empresa_auditar_bloqueio()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_acao VARCHAR(15);
    v_motivo TEXT;
    v_realizado_por UUID;
BEGIN
    IF NEW.status = 'BLOQUEADA'
        AND OLD.status IS DISTINCT FROM NEW.status
    THEN
        v_acao := 'BLOQUEIO';

    ELSIF OLD.status = 'BLOQUEADA'
        AND NEW.status IS DISTINCT FROM OLD.status
    THEN
        v_acao := 'DESBLOQUEIO';

    ELSE
        RETURN NEW;
    END IF;

    v_motivo :=
            NULLIF(
                    BTRIM(current_setting('fleetmanager.motivo', TRUE)),
                    ''
            );

    v_realizado_por :=
            NULLIF(
                    current_setting('fleetmanager.usuario_id', TRUE),
                    ''
            )::UUID;

    IF v_motivo IS NULL THEN
        RAISE EXCEPTION
            'O motivo é obrigatório para registrar o evento % da empresa %.',
            v_acao,
            NEW.id
            USING ERRCODE = '23514';
    END IF;

    INSERT INTO historico_bloqueio_empresa (
        id,
        empresa_id,
        acao,
        motivo,
        realizado_por
    )
    VALUES (
               gen_random_uuid(),
               NEW.id,
               v_acao,
               v_motivo,
               v_realizado_por
           );

    RETURN NEW;
END;
$function$;

-- Função: fn_empresa_usuario_auditar_papel
CREATE OR REPLACE FUNCTION public.fn_empresa_usuario_auditar_papel()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_alterado_por UUID;
BEGIN
    IF NEW.papel IS NOT DISTINCT FROM OLD.papel THEN
        RETURN NEW;
    END IF;

    v_alterado_por :=
            NULLIF(
                    current_setting('fleetmanager.usuario_id', TRUE),
                    ''
            )::UUID;

    IF v_alterado_por IS NULL THEN
        RAISE EXCEPTION
            'O responsável pela alteração do papel da associação % não foi informado.',
            NEW.id
            USING ERRCODE = '23514';
    END IF;

    INSERT INTO historico_papel_empresa (
        id,
        empresa_usuario_id,
        papel_anterior,
        papel_novo,
        alterado_por
    )
    VALUES (
               gen_random_uuid(),
               NEW.id,
               OLD.papel,
               NEW.papel,
               v_alterado_por
           );

    RETURN NEW;
END;
$function$;

-- Função: fn_vinculo_motorista_auditar_status
CREATE OR REPLACE FUNCTION public.fn_vinculo_motorista_auditar_status()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_motivo TEXT;
    v_alterado_por UUID;
BEGIN
    -- Ignora atualizações sem mudança efetiva de status.
    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NEW;
    END IF;

    v_motivo :=
            NULLIF(
                    BTRIM(current_setting('fleetmanager.motivo', TRUE)),
                    ''
            );

    IF v_motivo IS NULL THEN
        RAISE EXCEPTION
            'O motivo é obrigatório para alterar o status do vínculo %.',
            NEW.id
            USING ERRCODE = '23514';
    END IF;

    v_alterado_por :=
            NULLIF(
                    current_setting('fleetmanager.usuario_id', TRUE),
                    ''
            )::UUID;

    INSERT INTO historico_vinculo_empresa (
        id,
        vinculo_motorista_id,
        status_anterior,
        status_novo,
        motivo,
        alterado_por
    )
    VALUES (
               gen_random_uuid(),
               NEW.id,
               OLD.status,
               NEW.status,
               v_motivo,
               v_alterado_por
           );

    RETURN NEW;
END;
$function$;

-- Função: fn_vinculo_motorista_validar_historico
CREATE OR REPLACE FUNCTION public.fn_vinculo_motorista_validar_historico()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Ignora operações sem alteração efetiva de status.
    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NULL;
    END IF;

    -- Verifica se existe o histórico exato da transição.
    IF NOT EXISTS (
        SELECT 1
        FROM historico_vinculo_empresa h
        WHERE h.vinculo_motorista_id = NEW.id
          AND h.status_anterior = OLD.status
          AND h.status_novo = NEW.status
    ) THEN
        RAISE EXCEPTION
            'Não foi encontrado o histórico correspondente à transição do vínculo %: % -> %.',
            NEW.id,
            OLD.status,
            NEW.status
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- ---------------------------------------------------------------------
-- MÓDULO 3 — DISPOSITIVOS E AUTORIZAÇÃO OFFLINE
-- ---------------------------------------------------------------------

-- Função: fn_dispositivo_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_dispositivo_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Protege os dados de identidade e vínculo do dispositivo.
    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.usuario_id IS DISTINCT FROM OLD.usuario_id
        OR NEW.codigo_ativacao_id IS DISTINCT FROM OLD.codigo_ativacao_id
        OR NEW.credencial_hash IS DISTINCT FROM OLD.credencial_hash
        OR NEW.criado_em IS DISTINCT FROM OLD.criado_em THEN

        RAISE EXCEPTION
            'Os dados de identidade e vínculo do dispositivo são imutáveis.'
            USING ERRCODE = '23514';
    END IF;

    -- Um dispositivo revogado não pode retornar para ATIVO.
    IF OLD.status = 'REVOGADO'
        AND NEW.status IS DISTINCT FROM OLD.status THEN

        RAISE EXCEPTION
            'Um dispositivo revogado não pode ter seu status alterado.'
            USING ERRCODE = '23514';
    END IF;

    -- A única transição de status permitida é ATIVO -> REVOGADO.
    IF NEW.status IS DISTINCT FROM OLD.status
        AND NOT (
            OLD.status = 'ATIVO'
                AND NEW.status = 'REVOGADO'
            ) THEN

        RAISE EXCEPTION
            'Transição de status não permitida para o dispositivo.'
            USING ERRCODE = '23514';
    END IF;

    -- Os dados de revogação só podem ser preenchidos na revogação inicial.
    IF NOT (
        OLD.status = 'ATIVO'
            AND NEW.status = 'REVOGADO'
        ) THEN

        IF NEW.revogado_em IS DISTINCT FROM OLD.revogado_em
            OR NEW.motivo_revogacao IS DISTINCT FROM OLD.motivo_revogacao THEN

            RAISE EXCEPTION
                'Os dados de revogação não podem ser alterados após seu registro.'
                USING ERRCODE = '23514';
        END IF;
    END IF;

    -- nome_dispositivo e ultimo_acesso_em permanecem atualizáveis.
    RETURN NEW;
END;
$function$;

-- Função: fn_autorizacao_offline_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_autorizacao_offline_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION
            'Uma autorização offline emitida não pode ser alterada.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Uma autorização offline emitida não pode ser excluída.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- Função: fn_revogacao_autorizacao_offline_proteger_imutabilidade
CREATE OR REPLACE FUNCTION public.fn_revogacao_autorizacao_offline_proteger_imutabilidade()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION
            'Um registro de revogação de autorização offline é imutável e não pode ser alterado.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Um registro de revogação de autorização offline não pode ser excluído.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- ---------------------------------------------------------------------
-- MÓDULO 4 — VIAGENS E TELEMETRIA
-- ---------------------------------------------------------------------

-- Função: fn_viagem_evento_proteger_imutabilidade
CREATE OR REPLACE FUNCTION public.fn_viagem_evento_proteger_imutabilidade()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION
            'Um evento de viagem registrado não pode ser alterado.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Um evento de viagem registrado não pode ser excluído.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- Função: fn_viagem_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_viagem_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- INSERT: toda viagem deve iniciar em andamento.
    IF TG_OP = 'INSERT' THEN
        IF NEW.status IS DISTINCT FROM 'EM_ANDAMENTO' THEN
            RAISE EXCEPTION
                'Uma viagem deve ser criada com status EM_ANDAMENTO.'
                USING ERRCODE = '23514';
        END IF;

        RETURN NEW;
    END IF;

    -- DELETE: viagens não podem ser excluídas fisicamente.
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Uma viagem registrada não pode ser excluída.'
            USING ERRCODE = '23514';
    END IF;

    -- UPDATE: uma viagem encerrada é imutável.
    IF OLD.status = 'ENCERRADA' THEN
        RAISE EXCEPTION
            'Uma viagem encerrada não pode ser alterada.'
            USING ERRCODE = '23514';
    END IF;

    -- UPDATE: a única transição de status permitida é
    -- EM_ANDAMENTO -> ENCERRADA.
    IF NEW.status IS DISTINCT FROM OLD.status
        AND NOT (
            OLD.status = 'EM_ANDAMENTO'
                AND NEW.status = 'ENCERRADA'
            ) THEN

        RAISE EXCEPTION
            'Transição de status não permitida para a viagem.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------
-- MÓDULO 5 — FROTA, ABASTECIMENTOS, QUILOMETRAGEM E MANUTENÇÃO
-- ---------------------------------------------------------------------

-- Função: fn_alocacao_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_alocacao_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Novas alocações são permitidas.
    IF TG_OP = 'INSERT' THEN
        RETURN NEW;
    END IF;

    -- Exclusão física nunca é permitida.
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Uma alocação registrada não pode ser excluída.'
            USING ERRCODE = '23514';
    END IF;

    -- Alocações já encerradas são imutáveis.
    IF OLD.fim_em IS NOT NULL THEN
        RAISE EXCEPTION
            'Uma alocação encerrada não pode ser alterada.'
            USING ERRCODE = '23514';
    END IF;

    -- A única alteração permitida é preencher fim_em.
    IF NEW.fim_em IS NULL
        OR NEW.fim_em IS NOT DISTINCT FROM OLD.fim_em
        OR (TO_JSONB(NEW) - 'fim_em')
           IS DISTINCT FROM
           (TO_JSONB(OLD) - 'fim_em')
    THEN
        RAISE EXCEPTION
            'A única alteração permitida é encerrar a alocação preenchendo fim_em.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- Função: fn_historico_quilometragem_proteger_imutabilidade
CREATE OR REPLACE FUNCTION public.fn_historico_quilometragem_proteger_imutabilidade()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION
            'Um registro de histórico de quilometragem não pode ser alterado.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Um registro de histórico de quilometragem não pode ser excluído.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- Função: fn_historico_quilometragem_validar_correcao
CREATE OR REPLACE FUNCTION public.fn_historico_quilometragem_validar_correcao()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Leituras originais não precisam dessa validação.
    IF NEW.leitura_original_id IS NULL THEN
        RETURN NEW;
    END IF;

    -- A leitura referenciada deve ser original, nunca outra correção.
    IF EXISTS (
        SELECT 1
        FROM historico_quilometragem h
        WHERE h.id = NEW.leitura_original_id
          AND h.leitura_original_id IS NOT NULL
    ) THEN
        RAISE EXCEPTION
            'Uma correção de quilometragem deve referenciar uma leitura original, não outra correção.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$function$;

-- Função: fn_historico_manutencao_proteger_imutabilidade
CREATE OR REPLACE FUNCTION public.fn_historico_manutencao_proteger_imutabilidade()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION
            'Um registro do histórico de manutenção não pode ser alterado.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Um registro do histórico de manutenção não pode ser excluído.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;

-- Função: fn_manutencao_auditar_alteracoes
CREATE OR REPLACE FUNCTION public.fn_manutencao_auditar_alteracoes()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_usuario_id UUID;
    v_justificativa TEXT;
    v_valores_anteriores JSONB;
    v_valores_novos JSONB;
    v_campo RECORD;
BEGIN
    -- Recupera o contexto transacional disponibilizado pela API.
    v_usuario_id :=
            NULLIF(current_setting('fleetmanager.usuario_id', TRUE), '')::UUID;

    v_justificativa :=
            NULLIF(
                    BTRIM(current_setting('fleetmanager.justificativa', TRUE)),
                    ''
            );

    -- Responsável e justificativa são obrigatórios.
    IF v_usuario_id IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.usuario_id é obrigatório para auditar a manutenção.'
            USING ERRCODE = '23514';
    END IF;

    IF v_justificativa IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.justificativa é obrigatório para auditar a manutenção.'
            USING ERRCODE = '23514';
    END IF;

    -- INSERT: registra o estado inicial completo.
    IF TG_OP = 'INSERT' THEN
        v_valores_anteriores := '{}'::JSONB;
        v_valores_novos := TO_JSONB(NEW);

        -- UPDATE: registra somente os campos efetivamente alterados.
    ELSIF TG_OP = 'UPDATE' THEN
        v_valores_anteriores := '{}'::JSONB;
        v_valores_novos := '{}'::JSONB;

        FOR v_campo IN
            SELECT
                chave.key,
                chave.value AS valor_anterior,
                TO_JSONB(NEW) -> chave.key AS valor_novo
            FROM JSONB_EACH(TO_JSONB(OLD)) AS chave
            WHERE chave.value IS DISTINCT FROM (TO_JSONB(NEW) -> chave.key)
            LOOP
                v_valores_anteriores :=
                        v_valores_anteriores ||
                        JSONB_BUILD_OBJECT(v_campo.key, v_campo.valor_anterior);

                v_valores_novos :=
                        v_valores_novos ||
                        JSONB_BUILD_OBJECT(v_campo.key, v_campo.valor_novo);
            END LOOP;

        -- Não registra histórico quando nenhum campo mudou.
        IF v_valores_anteriores = '{}'::JSONB THEN
            RETURN NEW;
        END IF;
    END IF;

    -- Registra um único snapshot na mesma transação da operação principal.
    INSERT INTO historico_manutencao (
        id,
        manutencao_id,
        execucao_manutencao_id,
        alterado_por_usuario_id,
        valores_anteriores,
        valores_novos,
        justificativa
    )
    VALUES (
               gen_random_uuid(),
               NEW.id,
               NULL,
               v_usuario_id,
               v_valores_anteriores,
               v_valores_novos,
               v_justificativa
           );

    RETURN NEW;
END;
$function$;

-- Função: fn_execucao_manutencao_auditar_alteracoes
CREATE OR REPLACE FUNCTION public.fn_execucao_manutencao_auditar_alteracoes()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_usuario_id UUID;
    v_justificativa TEXT;
    v_valores_anteriores JSONB;
    v_valores_novos JSONB;
    v_campo RECORD;
BEGIN
    v_usuario_id :=
            NULLIF(current_setting('fleetmanager.usuario_id', TRUE), '')::UUID;

    v_justificativa :=
            NULLIF(
                    BTRIM(current_setting('fleetmanager.justificativa', TRUE)),
                    ''
            );

    IF v_usuario_id IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.usuario_id é obrigatório para auditar a execução da manutenção.'
            USING ERRCODE = '23514';
    END IF;

    IF v_justificativa IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.justificativa é obrigatório para auditar a execução da manutenção.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'INSERT' THEN
        v_valores_anteriores := '{}'::JSONB;
        v_valores_novos := TO_JSONB(NEW);

    ELSIF TG_OP = 'UPDATE' THEN
        v_valores_anteriores := '{}'::JSONB;
        v_valores_novos := '{}'::JSONB;

        FOR v_campo IN
            SELECT
                chave.key,
                chave.value AS valor_anterior,
                TO_JSONB(NEW) -> chave.key AS valor_novo
            FROM JSONB_EACH(TO_JSONB(OLD)) AS chave
            WHERE chave.value IS DISTINCT FROM (TO_JSONB(NEW) -> chave.key)
            LOOP
                v_valores_anteriores :=
                        v_valores_anteriores ||
                        JSONB_BUILD_OBJECT(v_campo.key, v_campo.valor_anterior);

                v_valores_novos :=
                        v_valores_novos ||
                        JSONB_BUILD_OBJECT(v_campo.key, v_campo.valor_novo);
            END LOOP;

        IF v_valores_anteriores = '{}'::JSONB THEN
            RETURN NEW;
        END IF;
    END IF;

    INSERT INTO historico_manutencao (
        id,
        manutencao_id,
        execucao_manutencao_id,
        alterado_por_usuario_id,
        valores_anteriores,
        valores_novos,
        justificativa
    )
    VALUES (
               gen_random_uuid(),
               NEW.manutencao_id,
               NEW.id,
               v_usuario_id,
               v_valores_anteriores,
               v_valores_novos,
               v_justificativa
           );

    RETURN NEW;
END;
$function$;

-- Função: fn_config_alerta_manutencao_especifica_auditar_alteracoes
CREATE OR REPLACE FUNCTION public.fn_config_alerta_manutencao_especifica_auditar_alteracoes()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_usuario_id UUID;
    v_justificativa TEXT;
    v_valores_anteriores JSONB;
    v_valores_novos JSONB;
    v_campo RECORD;
BEGIN
    v_usuario_id :=
            NULLIF(current_setting('fleetmanager.usuario_id', TRUE), '')::UUID;

    v_justificativa :=
            NULLIF(
                    BTRIM(current_setting('fleetmanager.justificativa', TRUE)),
                    ''
            );

    IF v_usuario_id IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.usuario_id é obrigatório para auditar a configuração específica.'
            USING ERRCODE = '23514';
    END IF;

    IF v_justificativa IS NULL THEN
        RAISE EXCEPTION
            'O contexto fleetmanager.justificativa é obrigatório para auditar a configuração específica.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'INSERT' THEN
        v_valores_anteriores := '{}'::JSONB;
        v_valores_novos := TO_JSONB(NEW);

    ELSIF TG_OP = 'UPDATE' THEN
        v_valores_anteriores := '{}'::JSONB;
        v_valores_novos := '{}'::JSONB;

        FOR v_campo IN
            SELECT
                chave.key,
                chave.value AS valor_anterior,
                TO_JSONB(NEW) -> chave.key AS valor_novo
            FROM JSONB_EACH(TO_JSONB(OLD)) AS chave
            WHERE chave.value IS DISTINCT FROM (TO_JSONB(NEW) -> chave.key)
            LOOP
                v_valores_anteriores :=
                        v_valores_anteriores ||
                        JSONB_BUILD_OBJECT(v_campo.key, v_campo.valor_anterior);

                v_valores_novos :=
                        v_valores_novos ||
                        JSONB_BUILD_OBJECT(v_campo.key, v_campo.valor_novo);
            END LOOP;

        IF v_valores_anteriores = '{}'::JSONB THEN
            RETURN NEW;
        END IF;
    END IF;

    INSERT INTO historico_manutencao (
        id,
        manutencao_id,
        execucao_manutencao_id,
        alterado_por_usuario_id,
        valores_anteriores,
        valores_novos,
        justificativa
    )
    VALUES (
               gen_random_uuid(),
               NEW.manutencao_id,
               NULL,
               v_usuario_id,
               v_valores_anteriores,
               v_valores_novos,
               v_justificativa
           );

    RETURN NEW;
END;
$function$;

-- Função: fn_alerta_manutencao_proteger_ciclo
CREATE OR REPLACE FUNCTION public.fn_alerta_manutencao_proteger_ciclo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Preserva os dados originais e a referência histórica do alerta.
    IF
        (TO_JSONB(NEW) - ARRAY['status', 'encerrado_em', 'motivo_encerramento'])
            IS DISTINCT FROM
            (TO_JSONB(OLD) - ARRAY['status', 'encerrado_em', 'motivo_encerramento'])
    THEN
        RAISE EXCEPTION
            'Os dados de identificação e referência histórica do alerta não podem ser alterados.'
            USING ERRCODE = '23514';
    END IF;

    -- Alerta encerrado é imutável.
    IF OLD.status = 'ENCERRADO' THEN
        IF TO_JSONB(NEW) IS DISTINCT FROM TO_JSONB(OLD) THEN
            RAISE EXCEPTION
                'Um alerta encerrado não pode ser alterado ou reativado.'
                USING ERRCODE = '23514';
        END IF;

        RETURN NEW;
    END IF;

    -- Atualização sem mudança de status não pode alterar os dados de encerramento.
    IF NEW.status = OLD.status THEN
        IF NEW.encerrado_em IS DISTINCT FROM OLD.encerrado_em
            OR NEW.motivo_encerramento IS DISTINCT FROM OLD.motivo_encerramento
        THEN
            RAISE EXCEPTION
                'Os dados de encerramento só podem ser definidos durante uma transição para ENCERRADO.'
                USING ERRCODE = '23514';
        END IF;

        RETURN NEW;
    END IF;

    -- ATIVO pode passar para VENCIDO ou ENCERRADO.
    IF OLD.status = 'ATIVO'
        AND NEW.status IN ('VENCIDO', 'ENCERRADO')
    THEN
        RETURN NEW;
    END IF;

    -- VENCIDO pode permanecer vencido ou ser encerrado.
    IF OLD.status = 'VENCIDO'
        AND NEW.status = 'ENCERRADO'
    THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION
        'Transição de status inválida para alerta de manutenção: % -> %.',
        OLD.status,
        NEW.status
        USING ERRCODE = '23514';
END;
$function$;

-- Função: fn_manutencao_encerrar_alertas
CREATE OR REPLACE FUNCTION public.fn_manutencao_encerrar_alertas()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_motivo_encerramento VARCHAR(20);
BEGIN
    -- Conclusão da manutenção.
    IF OLD.status IS DISTINCT FROM NEW.status
        AND NEW.status = 'CONCLUIDA'
    THEN
        v_motivo_encerramento := 'CONCLUSAO';

        -- Cancelamento da manutenção.
    ELSIF OLD.status IS DISTINCT FROM NEW.status
        AND NEW.status = 'CANCELADA'
    THEN
        v_motivo_encerramento := 'CANCELAMENTO';

        -- Reprogramação da manutenção.
    ELSIF OLD.data_prevista IS DISTINCT FROM NEW.data_prevista
        OR OLD.quilometragem_prevista
              IS DISTINCT FROM NEW.quilometragem_prevista
    THEN
        v_motivo_encerramento := 'REPROGRAMACAO';

    ELSE
        RETURN NEW;
    END IF;

    -- Encerra somente alertas ATIVOS.
    -- Alertas VENCIDOS permanecem preservados.
    UPDATE alerta_manutencao
    SET
        status = 'ENCERRADO',
        encerrado_em = CURRENT_TIMESTAMP,
        motivo_encerramento = v_motivo_encerramento
    WHERE manutencao_id = NEW.id
      AND status = 'ATIVO';

    RETURN NEW;
END;
$function$;

-- =====================================================================
-- FIM DA V009 — 29 funções criadas.
-- =====================================================================
