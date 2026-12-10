-- ============================================================================
-- V010__triggers_postgresql.sql
-- FleetManager
--
-- Criação das triggers dos módulos:
-- M1 - Usuários e Segurança
-- M2 - Empresas e Motoristas
-- M3 - Dispositivos e Autorizações Offline
-- M4 - Viagens e Telemetria
-- M5 - Frota, Abastecimentos, Quilometragem e Manutenção
--
-- Dependência: V009__funcoes_postgresql.sql
-- As funções já existentes na V009 são referenciadas pelas triggers abaixo.
-- Esta migration também cria a função adicional de proteção dos históricos
-- empresariais e atualiza a função de encerramento dos alertas de manutenção.
-- ============================================================================

-- ============================================================================
-- FUNÇÕES ADICIONAIS / ATUALIZADAS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_historico_empresa_proteger()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION
            'Um registro do histórico empresarial não pode ser alterado.'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION
            'Um registro do histórico empresarial não pode ser excluído.'
            USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$function$;


CREATE OR REPLACE FUNCTION public.fn_manutencao_encerrar_alertas()
RETURNS TRIGGER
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

    UPDATE public.alerta_manutencao
    SET
        status = 'ENCERRADO',
        encerrado_em = CURRENT_TIMESTAMP,
        motivo_encerramento = v_motivo_encerramento
    WHERE manutencao_id = NEW.id
      AND status IN ('ATIVO', 'VENCIDO');

    RETURN NEW;
END;
$function$;


-- ============================================================================
-- M1 - USUÁRIOS E SEGURANÇA (11 triggers)
-- ============================================================================

CREATE TRIGGER trg_historico_refresh_token_before_insert_update_validade
BEFORE INSERT OR UPDATE
ON public.historico_refresh_token
FOR EACH ROW
EXECUTE FUNCTION public.fn_refresh_token_validar_validade();


CREATE TRIGGER trg_historico_refresh_token_before_update_cadeia
BEFORE UPDATE OF sessao_usuario_id, substituido_por_id
ON public.historico_refresh_token
FOR EACH ROW
EXECUTE FUNCTION public.fn_refresh_token_validar_cadeia();


CREATE TRIGGER trg_historico_refresh_token_before_delete
BEFORE DELETE
ON public.historico_refresh_token
FOR EACH ROW
EXECUTE FUNCTION public.fn_refresh_token_proteger_exclusao();


CREATE TRIGGER trg_sessao_usuario_before_update_expiracao
BEFORE UPDATE OF expira_em
ON public.sessao_usuario
FOR EACH ROW
EXECUTE FUNCTION public.fn_sessao_validar_expiracao_tokens();


CREATE CONSTRAINT TRIGGER ctrg_usuario_email_validar_principal
AFTER INSERT OR UPDATE OR DELETE
ON public.usuario_email
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION public.fn_usuario_email_validar_principal();


CREATE CONSTRAINT TRIGGER ctrg_usuario_seguranca_validar_existencia
AFTER INSERT
ON public.usuario
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION public.fn_usuario_seguranca_validar_existencia();


CREATE TRIGGER trg_usuario_seguranca_before_delete
BEFORE DELETE
ON public.usuario_seguranca
FOR EACH ROW
EXECUTE FUNCTION public.fn_usuario_seguranca_proteger_exclusao();


CREATE TRIGGER trg_historico_login_before_update_delete
BEFORE UPDATE OR DELETE
ON public.historico_login
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_login_proteger();


CREATE TRIGGER trg_token_recuperacao_before_update_delete
BEFORE UPDATE OR DELETE
ON public.token_recuperacao_senha
FOR EACH ROW
EXECUTE FUNCTION public.fn_token_recuperacao_proteger_ciclo();


CREATE TRIGGER trg_token_verificacao_before_update_delete
BEFORE UPDATE OR DELETE
ON public.token_verificacao_email
FOR EACH ROW
EXECUTE FUNCTION public.fn_token_verificacao_proteger_ciclo();


CREATE CONSTRAINT TRIGGER ctrg_usuario_validar_email_principal
AFTER INSERT
ON public.usuario
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION public.fn_usuario_email_validar_principal();


-- ============================================================================
-- M2 - EMPRESAS E MOTORISTAS (9 triggers)
-- ============================================================================

CREATE TRIGGER trg_empresa_after_update_auditar_alteracoes
AFTER UPDATE
ON public.empresa
FOR EACH ROW
EXECUTE FUNCTION public.fn_empresa_auditar_alteracoes_cadastrais();


CREATE TRIGGER trg_empresa_after_update_auditar_bloqueio
AFTER UPDATE
ON public.empresa
FOR EACH ROW
EXECUTE FUNCTION public.fn_empresa_auditar_bloqueio();


CREATE TRIGGER trg_empresa_usuario_after_update_auditar_papel
AFTER UPDATE OF papel
ON public.empresa_usuario
FOR EACH ROW
EXECUTE FUNCTION public.fn_empresa_usuario_auditar_papel();


CREATE TRIGGER trg_vinculo_motorista_after_update_auditar_status
AFTER UPDATE OF status
ON public.vinculo_motorista
FOR EACH ROW
EXECUTE FUNCTION public.fn_vinculo_motorista_auditar_status();


CREATE CONSTRAINT TRIGGER ctrg_vinculo_motorista_validar_historico
AFTER UPDATE OF status
ON public.vinculo_motorista
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION public.fn_vinculo_motorista_validar_historico();


CREATE TRIGGER trg_historico_empresa_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.historico_empresa
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_empresa_proteger();


CREATE TRIGGER trg_historico_bloqueio_empresa_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.historico_bloqueio_empresa
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_empresa_proteger();


CREATE TRIGGER trg_historico_papel_empresa_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.historico_papel_empresa
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_empresa_proteger();


CREATE TRIGGER trg_historico_vinculo_empresa_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.historico_vinculo_empresa
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_empresa_proteger();


-- ============================================================================
-- M3 - DISPOSITIVOS E AUTORIZAÇÕES OFFLINE (3 triggers)
-- A coerência da origem da revogação é coberta por CHECK constraint e API.
-- ============================================================================

CREATE TRIGGER trg_dispositivo_before_update_proteger_ciclo
BEFORE UPDATE
ON public.dispositivo
FOR EACH ROW
EXECUTE FUNCTION public.fn_dispositivo_proteger_ciclo();


CREATE TRIGGER trg_autorizacao_offline_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.autorizacao_offline
FOR EACH ROW
EXECUTE FUNCTION public.fn_autorizacao_offline_proteger_ciclo();


CREATE TRIGGER trg_revogacao_autorizacao_offline_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.revogacao_autorizacao_offline
FOR EACH ROW
EXECUTE FUNCTION public.fn_revogacao_autorizacao_offline_proteger_imutabilidade();


-- ============================================================================
-- M4 - VIAGENS E TELEMETRIA (3 triggers)
-- ============================================================================

CREATE TRIGGER trg_viagem_evento_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.viagem_evento
FOR EACH ROW
EXECUTE FUNCTION public.fn_viagem_evento_proteger_imutabilidade();


CREATE TRIGGER trg_viagem_before_insert_update_validar_ciclo_vida
BEFORE INSERT OR UPDATE
ON public.viagem
FOR EACH ROW
EXECUTE FUNCTION public.fn_viagem_proteger_ciclo();


CREATE TRIGGER trg_viagem_before_delete_proteger
BEFORE DELETE
ON public.viagem
FOR EACH ROW
EXECUTE FUNCTION public.fn_viagem_proteger_ciclo();


-- ============================================================================
-- M5 - FROTA, ABASTECIMENTOS, QUILOMETRAGEM E MANUTENÇÃO (10 triggers)
-- ============================================================================

CREATE TRIGGER trg_alocacao_caminhao_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.alocacao_caminhao
FOR EACH ROW
EXECUTE FUNCTION public.fn_alocacao_proteger_ciclo();


CREATE TRIGGER trg_alocacao_reboque_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.alocacao_reboque
FOR EACH ROW
EXECUTE FUNCTION public.fn_alocacao_proteger_ciclo();


CREATE TRIGGER trg_historico_quilometragem_before_insert_validar_correcao
BEFORE INSERT
ON public.historico_quilometragem
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_quilometragem_validar_correcao();


CREATE TRIGGER trg_historico_quilometragem_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.historico_quilometragem
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_quilometragem_proteger_imutabilidade();


CREATE TRIGGER trg_manutencao_after_insert_update_auditar
AFTER INSERT OR UPDATE
ON public.manutencao
FOR EACH ROW
EXECUTE FUNCTION public.fn_manutencao_auditar_alteracoes();


CREATE TRIGGER trg_execucao_manutencao_after_insert_update_auditar
AFTER INSERT OR UPDATE
ON public.execucao_manutencao
FOR EACH ROW
EXECUTE FUNCTION public.fn_execucao_manutencao_auditar_alteracoes();


CREATE TRIGGER trg_config_alerta_manutencao_especifica_auditar
AFTER INSERT OR UPDATE
ON public.config_alerta_manutencao_especifica
FOR EACH ROW
EXECUTE FUNCTION public.fn_config_alerta_manutencao_especifica_auditar_alteracoes();


CREATE TRIGGER trg_alerta_manutencao_before_update_proteger_ciclo
BEFORE UPDATE
ON public.alerta_manutencao
FOR EACH ROW
EXECUTE FUNCTION public.fn_alerta_manutencao_proteger_ciclo();


CREATE TRIGGER trg_manutencao_after_update_encerrar_alertas
AFTER UPDATE
ON public.manutencao
FOR EACH ROW
EXECUTE FUNCTION public.fn_manutencao_encerrar_alertas();


CREATE TRIGGER trg_historico_manutencao_before_update_delete_proteger
BEFORE UPDATE OR DELETE
ON public.historico_manutencao
FOR EACH ROW
EXECUTE FUNCTION public.fn_historico_manutencao_proteger_imutabilidade();

-- ============================================================================
-- FIM DA V010
-- Total: 36 triggers
-- ============================================================================

