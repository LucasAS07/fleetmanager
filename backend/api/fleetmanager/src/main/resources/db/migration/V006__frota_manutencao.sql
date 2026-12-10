-- V006__frota_manutencao.sql
-- FleetManager | PostgreSQL 18.7
-- Módulo 5: Frota, Abastecimentos, Quilometragem e Manutenção
--
-- Pré-requisitos:
--   - V001: extensão btree_gist habilitada.
--   - V002: usuario.
--   - V003: empresa e vinculo_motorista.
--   - V005: demais módulos já criados, quando aplicável.
--
-- Deliberadamente NÃO inclui:
--   - FKs adiadas para V007.
--   - Índices complementares consolidados na V008.
--   - Funções e triggers de integridade/auditoria de V009/V010.
--
-- As garantias que dependem de triggers (placas globais, exatamente um
-- subtipo, coerência entre subtipo e quilometragem, imutabilidade etc.)
-- serão implementadas nas migrations próprias posteriores.

-- ---------------------------------------------------------------------
-- 1. veiculo_frota
-- ---------------------------------------------------------------------

CREATE TABLE veiculo_frota (
    id UUID NOT NULL,
    empresa_id UUID NOT NULL,
    numero_frota VARCHAR(30) NOT NULL,
    status VARCHAR(10) NOT NULL,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_veiculo_frota PRIMARY KEY (id),
    CONSTRAINT fk_veiculo_frota_empresa
        FOREIGN KEY (empresa_id)
        REFERENCES empresa (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_veiculo_frota_empresa_numero
        UNIQUE (empresa_id, numero_frota),
    CONSTRAINT ck_veiculo_frota_numero_frota_digitos
        CHECK (numero_frota ~ '^[0-9]+$'),
    CONSTRAINT ck_veiculo_frota_status
        CHECK (status IN ('ATIVO', 'INATIVO'))
);

-- ---------------------------------------------------------------------
-- 2. caminhao
-- ---------------------------------------------------------------------

CREATE TABLE caminhao (
    veiculo_frota_id UUID NOT NULL,
    placa VARCHAR(7) NOT NULL,

    CONSTRAINT pk_caminhao PRIMARY KEY (veiculo_frota_id),
    CONSTRAINT fk_caminhao_veiculo_frota
        FOREIGN KEY (veiculo_frota_id)
        REFERENCES veiculo_frota (id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_caminhao_placa_formato
        CHECK (
            char_length(placa) = 7
            AND placa = upper(placa)
            AND placa !~ '[^A-Z0-9]'
        )
);

-- ---------------------------------------------------------------------
-- 3. reboque
-- ---------------------------------------------------------------------

CREATE TABLE reboque (
    veiculo_frota_id UUID NOT NULL,
    placa1 VARCHAR(7) NOT NULL,
    placa2 VARCHAR(7),
    placa3 VARCHAR(7),
    marca VARCHAR(100) NOT NULL,
    modelo VARCHAR(150) NOT NULL,
    ano_fabricacao SMALLINT,
    ano_modelo SMALLINT,
    renavam VARCHAR(11),
    numero_chassi VARCHAR(17),

    CONSTRAINT pk_reboque PRIMARY KEY (veiculo_frota_id),
    CONSTRAINT fk_reboque_veiculo_frota
        FOREIGN KEY (veiculo_frota_id)
        REFERENCES veiculo_frota (id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_reboque_placa1_formato
        CHECK (
            char_length(placa1) = 7
            AND placa1 = upper(placa1)
            AND placa1 !~ '[^A-Z0-9]'
        ),
    CONSTRAINT ck_reboque_placa2_formato
        CHECK (
            placa2 IS NULL
            OR (
                char_length(placa2) = 7
                AND placa2 = upper(placa2)
                AND placa2 !~ '[^A-Z0-9]'
            )
        ),
    CONSTRAINT ck_reboque_placa3_formato
        CHECK (
            placa3 IS NULL
            OR (
                char_length(placa3) = 7
                AND placa3 = upper(placa3)
                AND placa3 !~ '[^A-Z0-9]'
            )
        )
);

-- ---------------------------------------------------------------------
-- 4. alocacao_caminhao
-- ---------------------------------------------------------------------

CREATE TABLE alocacao_caminhao (
    id UUID NOT NULL,
    caminhao_id UUID NOT NULL,
    vinculo_motorista_id UUID NOT NULL,
    inicio_em TIMESTAMPTZ NOT NULL,
    fim_em TIMESTAMPTZ,

    CONSTRAINT pk_alocacao_caminhao PRIMARY KEY (id),
    CONSTRAINT fk_alocacao_caminhao_caminhao
        FOREIGN KEY (caminhao_id)
        REFERENCES caminhao (veiculo_frota_id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_alocacao_caminhao_vinculo
        FOREIGN KEY (vinculo_motorista_id)
        REFERENCES vinculo_motorista (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_alocacao_caminhao_id_vinculo
        UNIQUE (id, vinculo_motorista_id),
    CONSTRAINT ck_alocacao_caminhao_intervalo
        CHECK (fim_em IS NULL OR fim_em > inicio_em),
    CONSTRAINT ex_alocacao_caminhao_por_caminhao
        EXCLUDE USING gist (
            caminhao_id WITH =,
            tstzrange(inicio_em, fim_em, '[)') WITH &&
        ),
    CONSTRAINT ex_alocacao_caminhao_por_vinculo
        EXCLUDE USING gist (
            vinculo_motorista_id WITH =,
            tstzrange(inicio_em, fim_em, '[)') WITH &&
        )
);

-- ---------------------------------------------------------------------
-- 5. alocacao_reboque
-- ---------------------------------------------------------------------

CREATE TABLE alocacao_reboque (
    id UUID NOT NULL,
    reboque_id UUID NOT NULL,
    vinculo_motorista_id UUID NOT NULL,
    inicio_em TIMESTAMPTZ NOT NULL,
    fim_em TIMESTAMPTZ,

    CONSTRAINT pk_alocacao_reboque PRIMARY KEY (id),
    CONSTRAINT fk_alocacao_reboque_reboque
        FOREIGN KEY (reboque_id)
        REFERENCES reboque (veiculo_frota_id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_alocacao_reboque_vinculo
        FOREIGN KEY (vinculo_motorista_id)
        REFERENCES vinculo_motorista (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_alocacao_reboque_id_vinculo
        UNIQUE (id, vinculo_motorista_id),
    CONSTRAINT ck_alocacao_reboque_intervalo
        CHECK (fim_em IS NULL OR fim_em > inicio_em),
    CONSTRAINT ex_alocacao_reboque_por_reboque
        EXCLUDE USING gist (
            reboque_id WITH =,
            tstzrange(inicio_em, fim_em, '[)') WITH &&
        ),
    CONSTRAINT ex_alocacao_reboque_por_vinculo
        EXCLUDE USING gist (
            vinculo_motorista_id WITH =,
            tstzrange(inicio_em, fim_em, '[)') WITH &&
        )
);

-- ---------------------------------------------------------------------
-- 6. abastecimento
-- ---------------------------------------------------------------------

CREATE TABLE abastecimento (
    id UUID NOT NULL,
    caminhao_id UUID NOT NULL,
    motorista_responsavel_id UUID,
    registrado_por_usuario_id UUID NOT NULL,
    identificador_coletor UUID,
    posto VARCHAR(200) NOT NULL,
    litros NUMERIC(12,3) NOT NULL,
    quilometragem NUMERIC(12,2) NOT NULL,
    valor_total NUMERIC(14,2),
    abastecido_em TIMESTAMPTZ NOT NULL,
    origem VARCHAR(10) NOT NULL,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_abastecimento PRIMARY KEY (id),
    CONSTRAINT fk_abastecimento_caminhao
        FOREIGN KEY (caminhao_id)
        REFERENCES caminhao (veiculo_frota_id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_abastecimento_motorista
        FOREIGN KEY (motorista_responsavel_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_abastecimento_registrado_por
        FOREIGN KEY (registrado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_abastecimento_litros
        CHECK (litros > 0),
    CONSTRAINT ck_abastecimento_quilometragem
        CHECK (quilometragem >= 0),
    CONSTRAINT ck_abastecimento_valor_total
        CHECK (valor_total IS NULL OR valor_total >= 0),
    CONSTRAINT ck_abastecimento_origem
        CHECK (origem IN ('COLLECTOR', 'WEB'))
);


-- ---------------------------------------------------------------------
-- 7. historico_quilometragem
-- ---------------------------------------------------------------------

CREATE TABLE historico_quilometragem (
    id UUID NOT NULL,
    caminhao_id UUID NOT NULL,
    quilometragem NUMERIC(12,2) NOT NULL,
    origem VARCHAR(10) NOT NULL,
    viagem_id UUID,
    registrado_por_usuario_id UUID,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    leitura_original_id UUID,
    justificativa TEXT,

    CONSTRAINT pk_historico_quilometragem PRIMARY KEY (id),
    CONSTRAINT fk_historico_quilometragem_caminhao
        FOREIGN KEY (caminhao_id)
        REFERENCES caminhao (veiculo_frota_id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_historico_quilometragem_usuario
        FOREIGN KEY (registrado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_historico_quilometragem_id_caminhao
        UNIQUE (id, caminhao_id),
    CONSTRAINT fk_historico_quilometragem_leitura_original
        FOREIGN KEY (leitura_original_id, caminhao_id)
        REFERENCES historico_quilometragem (id, caminhao_id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_historico_quilometragem_origem
        CHECK (origem IN ('TELEMETRIA', 'MANUAL')),
    CONSTRAINT ck_historico_quilometragem_valor
        CHECK (quilometragem >= 0),
    CONSTRAINT ck_historico_quilometragem_regras_registro
        CHECK (
            (
                leitura_original_id IS NULL
                AND (
                    (origem = 'TELEMETRIA' AND viagem_id IS NOT NULL)
                    OR
                    (origem = 'MANUAL' AND registrado_por_usuario_id IS NOT NULL)
                )
            )
            OR
            (
                leitura_original_id IS NOT NULL
                AND origem = 'MANUAL'
                AND registrado_por_usuario_id IS NOT NULL
                AND justificativa IS NOT NULL
                AND btrim(justificativa) <> ''
            )
        )
);

-- ---------------------------------------------------------------------
-- 8. manutencao
-- ---------------------------------------------------------------------

CREATE TABLE manutencao (
    id UUID NOT NULL,
    veiculo_frota_id UUID NOT NULL,
    tipo VARCHAR(12) NOT NULL,
    descricao TEXT NOT NULL,
    status VARCHAR(15) NOT NULL,
    data_prevista DATE,
    quilometragem_prevista NUMERIC(12,2),
    valor_previsto NUMERIC(14,2),
    criado_por_usuario_id UUID NOT NULL,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_manutencao PRIMARY KEY (id),
    CONSTRAINT fk_manutencao_veiculo_frota
        FOREIGN KEY (veiculo_frota_id)
        REFERENCES veiculo_frota (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_manutencao_criado_por
        FOREIGN KEY (criado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_manutencao_tipo
        CHECK (tipo IN ('PREVENTIVA', 'CORRETIVA')),
    CONSTRAINT ck_manutencao_status
        CHECK (status IN ('PLANEJADA', 'EM_ANDAMENTO', 'CONCLUIDA', 'CANCELADA')),
    CONSTRAINT ck_manutencao_descricao
        CHECK (btrim(descricao) <> ''),
    CONSTRAINT ck_manutencao_quilometragem_prevista
        CHECK (quilometragem_prevista IS NULL OR quilometragem_prevista >= 0),
    CONSTRAINT ck_manutencao_valor_previsto
        CHECK (valor_previsto IS NULL OR valor_previsto >= 0)
);

-- ---------------------------------------------------------------------
-- 9. config_alerta_manutencao
-- ---------------------------------------------------------------------

CREATE TABLE config_alerta_manutencao (
    id UUID NOT NULL,
    empresa_id UUID NOT NULL,
    antecedencia_dias INTEGER,
    antecedencia_quilometragem NUMERIC(12,2),
    ativo BOOLEAN NOT NULL DEFAULT TRUE,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_por_usuario_id UUID NOT NULL,

    CONSTRAINT pk_config_alerta_manutencao PRIMARY KEY (id),
    CONSTRAINT fk_config_alerta_manutencao_empresa
        FOREIGN KEY (empresa_id)
        REFERENCES empresa (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_config_alerta_manutencao_atualizado_por
        FOREIGN KEY (atualizado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_config_alerta_manutencao_empresa
        UNIQUE (empresa_id),
    CONSTRAINT ck_config_alerta_manutencao_dias
        CHECK (antecedencia_dias IS NULL OR antecedencia_dias >= 0),
    CONSTRAINT ck_config_alerta_manutencao_quilometragem
        CHECK (
            antecedencia_quilometragem IS NULL
            OR antecedencia_quilometragem >= 0
        ),
    CONSTRAINT ck_config_alerta_manutencao_antecedencia
        CHECK (
            antecedencia_dias IS NOT NULL
            OR antecedencia_quilometragem IS NOT NULL
        )
);

-- ---------------------------------------------------------------------
-- 10. execucao_manutencao
-- ---------------------------------------------------------------------

CREATE TABLE execucao_manutencao (
    id UUID NOT NULL,
    manutencao_id UUID NOT NULL,
    descricao TEXT NOT NULL,
    executado_por TEXT,
    registrado_por_usuario_id UUID NOT NULL,
    executado_em DATE NOT NULL,
    quilometragem NUMERIC(12,2),
    custo NUMERIC(14,2),
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_execucao_manutencao PRIMARY KEY (id),
    CONSTRAINT fk_execucao_manutencao_manutencao
        FOREIGN KEY (manutencao_id)
        REFERENCES manutencao (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_execucao_manutencao_registrado_por
        FOREIGN KEY (registrado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_execucao_manutencao_id_manutencao
        UNIQUE (id, manutencao_id),
    CONSTRAINT ck_execucao_manutencao_descricao
        CHECK (btrim(descricao) <> ''),
    CONSTRAINT ck_execucao_manutencao_quilometragem
        CHECK (quilometragem IS NULL OR quilometragem >= 0),
    CONSTRAINT ck_execucao_manutencao_custo
        CHECK (custo IS NULL OR custo >= 0)
);

-- ---------------------------------------------------------------------
-- 11. config_alerta_manutencao_especifica
-- ---------------------------------------------------------------------

CREATE TABLE config_alerta_manutencao_especifica (
    id UUID NOT NULL,
    manutencao_id UUID NOT NULL,
    antecedencia_dias INTEGER,
    antecedencia_quilometragem NUMERIC(12,2),
    criado_por_usuario_id UUID NOT NULL,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ativo BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT pk_config_alerta_manutencao_especifica PRIMARY KEY (id),
    CONSTRAINT fk_config_alerta_manutencao_especifica_manutencao
        FOREIGN KEY (manutencao_id)
        REFERENCES manutencao (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_config_alerta_manutencao_especifica_criado_por
        FOREIGN KEY (criado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT uq_config_alerta_manutencao_especifica_manutencao
        UNIQUE (manutencao_id),
    CONSTRAINT ck_config_alerta_manutencao_especifica_dias
        CHECK (antecedencia_dias IS NULL OR antecedencia_dias >= 0),
    CONSTRAINT ck_config_alerta_manutencao_especifica_quilometragem
        CHECK (
            antecedencia_quilometragem IS NULL
            OR antecedencia_quilometragem >= 0
        ),
    CONSTRAINT ck_config_alerta_manutencao_especifica_antecedencia
        CHECK (
            antecedencia_dias IS NOT NULL
            OR antecedencia_quilometragem IS NOT NULL
        )
);

-- ---------------------------------------------------------------------
-- 12. historico_manutencao
-- ---------------------------------------------------------------------

CREATE TABLE historico_manutencao (
    id UUID NOT NULL,
    manutencao_id UUID NOT NULL,
    execucao_manutencao_id UUID,
    alterado_por_usuario_id UUID NOT NULL,
    valores_anteriores JSONB NOT NULL,
    valores_novos JSONB NOT NULL,
    justificativa TEXT NOT NULL,
    criado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_historico_manutencao PRIMARY KEY (id),
    CONSTRAINT fk_historico_manutencao_manutencao
        FOREIGN KEY (manutencao_id)
        REFERENCES manutencao (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_historico_manutencao_alterado_por
        FOREIGN KEY (alterado_por_usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,
    CONSTRAINT fk_historico_manutencao_execucao
        FOREIGN KEY (execucao_manutencao_id, manutencao_id)
        REFERENCES execucao_manutencao (id, manutencao_id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_historico_manutencao_valores_anteriores_objeto
        CHECK (jsonb_typeof(valores_anteriores) = 'object'),
    CONSTRAINT ck_historico_manutencao_valores_novos_objeto
        CHECK (jsonb_typeof(valores_novos) = 'object'),
    CONSTRAINT ck_historico_manutencao_justificativa
        CHECK (btrim(justificativa) <> '')
);

-- ---------------------------------------------------------------------
-- 13. alerta_manutencao
-- ---------------------------------------------------------------------

CREATE TABLE alerta_manutencao (
    id UUID NOT NULL,
    manutencao_id UUID NOT NULL,
    tipo_alerta VARCHAR(15) NOT NULL,
    status VARCHAR(10) NOT NULL,
    gerado_em TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    data_prevista_referencia DATE,
    quilometragem_prevista_referencia NUMERIC(12,2),
    encerrado_em TIMESTAMPTZ,
    motivo_encerramento VARCHAR(20),

    CONSTRAINT pk_alerta_manutencao PRIMARY KEY (id),
    CONSTRAINT fk_alerta_manutencao_manutencao
        FOREIGN KEY (manutencao_id)
        REFERENCES manutencao (id)
        ON DELETE RESTRICT,
    CONSTRAINT ck_alerta_manutencao_tipo
        CHECK (tipo_alerta IN ('DATA', 'QUILOMETRAGEM')),
    CONSTRAINT ck_alerta_manutencao_status
        CHECK (status IN ('ATIVO', 'ENCERRADO', 'VENCIDO')),
    CONSTRAINT ck_alerta_manutencao_referencia
        CHECK (
            (
                tipo_alerta = 'DATA'
                AND data_prevista_referencia IS NOT NULL
                AND quilometragem_prevista_referencia IS NULL
            )
            OR
            (
                tipo_alerta = 'QUILOMETRAGEM'
                AND data_prevista_referencia IS NULL
                AND quilometragem_prevista_referencia IS NOT NULL
            )
        ),
    CONSTRAINT ck_alerta_manutencao_quilometragem_referencia
        CHECK (
            quilometragem_prevista_referencia IS NULL
            OR quilometragem_prevista_referencia >= 0
        ),
    CONSTRAINT ck_alerta_manutencao_encerramento
        CHECK (
            (
                status IN ('ATIVO', 'VENCIDO')
                AND encerrado_em IS NULL
                AND motivo_encerramento IS NULL
            )
            OR
            (
                status = 'ENCERRADO'
                AND encerrado_em IS NOT NULL
                AND motivo_encerramento IS NOT NULL
                AND btrim(motivo_encerramento) <> ''
            )
        )
);

-- ---------------------------------------------------------------------
-- Fim da V006.
-- Índices complementares serão consolidados na V008.
-- Funções/triggers de integridade serão criadas na V009/V010.
-- ---------------------------------------------------------------------
