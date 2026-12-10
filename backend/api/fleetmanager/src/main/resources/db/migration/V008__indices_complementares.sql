-- ============================================================================
-- FleetManager
-- Migration: V008__indices_complementares.sql
-- PostgreSQL alvo: 18.7
--
-- Escopo:
--   Somente índices complementares aprovados no planejamento global da V008
--   que não foram criados nas migrations V002 a V007.
--
-- Revisão de duplicidades:
--   - M1: índices aplicáveis já existem nas V002/V003; não repetir PK/UNIQUE
--     nem índices parciais já criados.
--   - M2: índices aplicáveis já existem na V003. A unicidade de
--     empresa.nome_normalizado já é garantida por uq_empresa_nome_normalizado.
--   - M3: índices aplicáveis já existem na V004.
--   - M4: índices aplicáveis já existem na V005.
--   - M5: índices complementares abaixo não foram criados na V006.
--
-- Observações de reconciliação:
--   1. O planejamento M1 cita usuario.email e usuario.email_pendente, mas
--      essas colunas não existem na estrutura da V002. O e-mail é armazenado
--      em usuario_email; sua coluna email já possui UNIQUE. Nenhum índice
--      especulativo foi criado.
--   2. O planejamento M2 cita índice único por expressão sobre nome. A V003
--      possui a coluna nome_normalizado e UNIQUE (nome_normalizado). Não foi
--      criado índice adicional por expressão, evitando duplicar a garantia
--      sem decisão específica para alterar o modelo físico.
--
-- Esta migration não cria índices para PKs, UNIQUEs ou EXCLUDE já existentes.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- M5 — Frota, Abastecimentos, Quilometragem e Manutenção
-- ---------------------------------------------------------------------------

-- 1. VEICULO_FROTA
CREATE INDEX ix_veiculo_frota_empresa_status
    ON veiculo_frota (empresa_id, status);

-- 2. ABASTECIMENTO
CREATE INDEX ix_abastecimento_caminhao_abastecido
    ON abastecimento (caminhao_id, abastecido_em DESC);

CREATE INDEX ix_abastecimento_motorista_abastecido
    ON abastecimento (motorista_responsavel_id, abastecido_em DESC);

CREATE INDEX ix_abastecimento_registrado_criado
    ON abastecimento (registrado_por_usuario_id, criado_em DESC);

CREATE UNIQUE INDEX uq_abastecimento_identificador_coletor
    ON abastecimento (identificador_coletor)
    WHERE identificador_coletor IS NOT NULL;

-- 3. HISTORICO_QUILOMETRAGEM
CREATE INDEX ix_historico_quilometragem_caminhao_criado
    ON historico_quilometragem (caminhao_id, criado_em DESC);

CREATE INDEX ix_historico_quilometragem_viagem
    ON historico_quilometragem (viagem_id)
    WHERE viagem_id IS NOT NULL;

CREATE INDEX ix_historico_quilometragem_leitura_original_criado
    ON historico_quilometragem (leitura_original_id, criado_em DESC);

-- 4. MANUTENCAO
CREATE INDEX ix_manutencao_veiculo_criado
    ON manutencao (veiculo_frota_id, criado_em DESC);

CREATE INDEX ix_manutencao_status_data_prevista
    ON manutencao (status, data_prevista);

CREATE INDEX ix_manutencao_veiculo_status
    ON manutencao (veiculo_frota_id, status);

-- 5. EXECUCAO_MANUTENCAO
CREATE INDEX ix_execucao_manutencao_manutencao_executado
    ON execucao_manutencao (manutencao_id, executado_em DESC);

CREATE INDEX ix_execucao_manutencao_registrado_criado
    ON execucao_manutencao (registrado_por_usuario_id, criado_em DESC);

-- 6. HISTORICO_MANUTENCAO
CREATE INDEX ix_historico_manutencao_manutencao_criado
    ON historico_manutencao (manutencao_id, criado_em DESC);

CREATE INDEX ix_historico_manutencao_execucao_criado
    ON historico_manutencao (execucao_manutencao_id, criado_em DESC);

CREATE INDEX ix_historico_manutencao_alterado_por_criado
    ON historico_manutencao (alterado_por_usuario_id, criado_em DESC);

-- 7. CONFIG_ALERTA_MANUTENCAO
CREATE INDEX ix_config_alerta_manutencao_atualizado_por_em
    ON config_alerta_manutencao (atualizado_por_usuario_id, atualizado_em DESC);

-- 8. CONFIG_ALERTA_MANUTENCAO_ESPECIFICA
CREATE INDEX ix_config_alerta_manutencao_especifica_criado_por_em
    ON config_alerta_manutencao_especifica (criado_por_usuario_id, criado_em DESC);

-- 9. ALERTA_MANUTENCAO
CREATE INDEX ix_alerta_manutencao_manutencao_gerado
    ON alerta_manutencao (manutencao_id, gerado_em DESC);

CREATE INDEX ix_alerta_manutencao_status_gerado
    ON alerta_manutencao (status, gerado_em DESC);

CREATE UNIQUE INDEX uq_alerta_manutencao_data_historico
    ON alerta_manutencao (manutencao_id, data_prevista_referencia)
    WHERE tipo_alerta = 'DATA';

CREATE UNIQUE INDEX uq_alerta_manutencao_quilometragem_historico
    ON alerta_manutencao (manutencao_id, quilometragem_prevista_referencia)
    WHERE tipo_alerta = 'QUILOMETRAGEM';

-- Fim da V008.
