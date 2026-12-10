-- ============================================================================
-- FleetManager
-- Migration: V005__viagens_telemetria.sql
-- PostgreSQL alvo: 18.7
--
-- Módulo 4 - Viagens e Telemetria
-- Entidades:
--   1. viagem
--   2. viagem_evento
--   3. viagem_despesa
--
-- Dependências existentes:
--   - usuario (V002)
--   - vinculo_motorista (V003)
--   - dispositivo e autorizacao_offline (V004)
--
-- Dependências adiadas para V007:
--   - viagem(alocacao_caminhao_id, vinculo_motorista_id)
--       -> alocacao_caminhao(id, vinculo_motorista_id)
--   - viagem(alocacao_reboque_id, vinculo_motorista_id)
--       -> alocacao_reboque(id, vinculo_motorista_id)
--
-- Nota de compatibilidade:
--   A auditoria global aprovou UNIQUE (id, dispositivo_id, usuario_id) em
--   autorizacao_offline para suportar a FK composta de viagem. Essa chave
--   candidata não constou no arquivo V004 entregue anteriormente. Como o
--   banco de testes já recebeu V004 manualmente, esta migration acrescenta
--   a constraint antes de criar a FK dependente. Na integração Flyway,
--   consolidar a mesma constraint no arquivo-fonte V004 antes de aplicar
--   a sequência em um banco novo, evitando alteração retroativa de migration
--   já aplicada.
--
-- Não executar esta migration antes da revisão e aprovação explícita.
-- ============================================================================

-- Pré-requisito de integridade referencial aprovado na auditoria global.
ALTER TABLE autorizacao_offline
    ADD CONSTRAINT uq_autorizacao_offline_id_dispositivo_usuario
    UNIQUE (id, dispositivo_id, usuario_id);

-- 1. VIAGEM
CREATE TABLE viagem (
    id                          UUID            NOT NULL,
    identificador_coletor       UUID            NOT NULL,
    id_externo                  VARCHAR(100),
    motorista_id                UUID            NOT NULL,
    dispositivo_id              UUID            NOT NULL,
    vinculo_motorista_id        UUID,
    autorizacao_offline_id      UUID,
    alocacao_caminhao_id        UUID,
    alocacao_reboque_id         UUID,

    iniciada_em                 TIMESTAMPTZ     NOT NULL,
    encerrada_em                TIMESTAMPTZ,
    status                      VARCHAR(15)     NOT NULL,
    motivo_encerramento         VARCHAR(100),
    recebida_em                 TIMESTAMPTZ     NOT NULL,
    atualizado_em               TIMESTAMPTZ     NOT NULL,

    duracao_segundos            NUMERIC(14,3),
    tempo_movimento_segundos    NUMERIC(14,3),
    tempo_jogo_ms               BIGINT,

    carga_nome                  VARCHAR(200),
    carga_peso                  NUMERIC(12,3),
    origem_cidade               VARCHAR(150),
    origem_empresa              VARCHAR(200),
    destino_cidade              VARCHAR(150),
    destino_empresa             VARCHAR(200),
    distancia_jogo_km           NUMERIC(12,3),

    marca_caminhao_jogo         VARCHAR(100),
    modelo_caminhao_jogo        VARCHAR(150),
    placa_caminhao_jogo         VARCHAR(20),
    modelo_reboque_jogo         VARCHAR(150),
    segundo_modelo_reboque_jogo VARCHAR(150),

    receita_bruta               NUMERIC(14,2),
    despesas                    NUMERIC(14,2),
    lucro_liquido               NUMERIC(14,2),
    multas                      NUMERIC(14,2),
    pedagios                    NUMERIC(14,2),
    custo_combustivel           NUMERIC(14,2),
    cotacao_euro                NUMERIC(12,4),

    velocidade_media            NUMERIC(10,2),
    velocidade_maxima           NUMERIC(10,2),
    combustivel_consumido       NUMERIC(12,3),
    consumo_medio               NUMERIC(12,4),
    dano_caminhao               NUMERIC(8,3),
    dano_carga                  NUMERIC(8,3),

    json_original               JSONB,

    CONSTRAINT pk_viagem
        PRIMARY KEY (id),

    CONSTRAINT fk_viagem_motorista
        FOREIGN KEY (motorista_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_viagem_dispositivo_motorista
        FOREIGN KEY (dispositivo_id, motorista_id)
        REFERENCES dispositivo (id, usuario_id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_viagem_autorizacao_dispositivo_motorista
        FOREIGN KEY (autorizacao_offline_id, dispositivo_id, motorista_id)
        REFERENCES autorizacao_offline (id, dispositivo_id, usuario_id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_viagem_vinculo_motorista
        FOREIGN KEY (vinculo_motorista_id)
        REFERENCES vinculo_motorista (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_viagem_identificador_coletor
        UNIQUE (identificador_coletor),

    CONSTRAINT ck_viagem_status
        CHECK (status IN ('EM_ANDAMENTO', 'ENCERRADA')),

    CONSTRAINT ck_viagem_ciclo_vida
        CHECK (
            (
                status = 'EM_ANDAMENTO'
                AND encerrada_em IS NULL
            )
            OR
            (
                status = 'ENCERRADA'
                AND encerrada_em IS NOT NULL
            )
        ),

    CONSTRAINT ck_viagem_encerramento_temporal
        CHECK (
            encerrada_em IS NULL
            OR encerrada_em >= iniciada_em
        ),

    CONSTRAINT ck_viagem_alocacao_caminhao_exige_vinculo
        CHECK (
            alocacao_caminhao_id IS NULL
            OR vinculo_motorista_id IS NOT NULL
        ),

    CONSTRAINT ck_viagem_alocacao_reboque_exige_vinculo
        CHECK (
            alocacao_reboque_id IS NULL
            OR vinculo_motorista_id IS NOT NULL
        ),

    CONSTRAINT ck_viagem_duracao_nao_negativa
        CHECK (duracao_segundos IS NULL OR duracao_segundos >= 0),

    CONSTRAINT ck_viagem_tempo_movimento_nao_negativo
        CHECK (tempo_movimento_segundos IS NULL OR tempo_movimento_segundos >= 0),

    CONSTRAINT ck_viagem_tempo_jogo_nao_negativo
        CHECK (tempo_jogo_ms IS NULL OR tempo_jogo_ms >= 0),

    CONSTRAINT ck_viagem_carga_peso_nao_negativo
        CHECK (carga_peso IS NULL OR carga_peso >= 0),

    CONSTRAINT ck_viagem_distancia_jogo_nao_negativa
        CHECK (distancia_jogo_km IS NULL OR distancia_jogo_km >= 0),

    CONSTRAINT ck_viagem_velocidade_media_nao_negativa
        CHECK (velocidade_media IS NULL OR velocidade_media >= 0),

    CONSTRAINT ck_viagem_velocidade_maxima_nao_negativa
        CHECK (velocidade_maxima IS NULL OR velocidade_maxima >= 0),

    CONSTRAINT ck_viagem_combustivel_consumido_nao_negativo
        CHECK (combustivel_consumido IS NULL OR combustivel_consumido >= 0),

    CONSTRAINT ck_viagem_consumo_medio_nao_negativo
        CHECK (consumo_medio IS NULL OR consumo_medio >= 0),

    CONSTRAINT ck_viagem_dano_caminhao_intervalo
        CHECK (dano_caminhao IS NULL OR dano_caminhao BETWEEN 0 AND 100),

    CONSTRAINT ck_viagem_dano_carga_intervalo
        CHECK (dano_carga IS NULL OR dano_carga BETWEEN 0 AND 100)
);

-- Índices aprovados para viagem.
CREATE UNIQUE INDEX uq_viagem_id_externo
    ON viagem (id_externo)
    WHERE id_externo IS NOT NULL;

CREATE INDEX ix_viagem_motorista_iniciada
    ON viagem (motorista_id, iniciada_em DESC);

CREATE INDEX ix_viagem_dispositivo
    ON viagem (dispositivo_id);

CREATE INDEX ix_viagem_vinculo_motorista
    ON viagem (vinculo_motorista_id);

CREATE INDEX ix_viagem_autorizacao_offline
    ON viagem (autorizacao_offline_id);

CREATE INDEX ix_viagem_alocacao_caminhao
    ON viagem (alocacao_caminhao_id);

CREATE INDEX ix_viagem_alocacao_reboque
    ON viagem (alocacao_reboque_id);

CREATE INDEX ix_viagem_status_iniciada
    ON viagem (status, iniciada_em DESC);

CREATE INDEX ix_viagem_iniciada
    ON viagem (iniciada_em DESC);

CREATE UNIQUE INDEX uq_viagem_alocacao_caminhao_em_andamento
    ON viagem (alocacao_caminhao_id)
    WHERE status = 'EM_ANDAMENTO'
      AND alocacao_caminhao_id IS NOT NULL;

CREATE UNIQUE INDEX uq_viagem_alocacao_reboque_em_andamento
    ON viagem (alocacao_reboque_id)
    WHERE status = 'EM_ANDAMENTO'
      AND alocacao_reboque_id IS NOT NULL;

-- 2. VIAGEM_EVENTO
CREATE TABLE viagem_evento (
    id                      UUID            NOT NULL,
    viagem_id               UUID            NOT NULL,
    identificador_coletor   UUID            NOT NULL,
    id_externo              VARCHAR(64),
    tipo_evento             VARCHAR(100)    NOT NULL,
    titulo                  VARCHAR(200)    NOT NULL,
    detalhe                 TEXT,
    dados                   JSONB,
    ocorrido_em             TIMESTAMPTZ     NOT NULL,
    recebido_em             TIMESTAMPTZ     NOT NULL,
    json_original           JSONB,

    CONSTRAINT pk_viagem_evento
        PRIMARY KEY (id),

    CONSTRAINT fk_viagem_evento_viagem
        FOREIGN KEY (viagem_id)
        REFERENCES viagem (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_viagem_evento_identificador_coletor
        UNIQUE (identificador_coletor),

    CONSTRAINT uq_viagem_evento_id_externo
        UNIQUE (id_externo)
);

CREATE INDEX ix_viagem_evento_viagem_ocorrido
    ON viagem_evento (viagem_id, ocorrido_em DESC);

-- 3. VIAGEM_DESPESA
CREATE TABLE viagem_despesa (
    id                      UUID            NOT NULL,
    viagem_id               UUID            NOT NULL,
    identificador_coletor   UUID            NOT NULL,
    tipo                    VARCHAR(100)    NOT NULL,
    valor                   NUMERIC(14,2)   NOT NULL,
    ocorrido_em             TIMESTAMPTZ,
    recebido_em             TIMESTAMPTZ     NOT NULL,
    json_original           JSONB,

    CONSTRAINT pk_viagem_despesa
        PRIMARY KEY (id),

    CONSTRAINT fk_viagem_despesa_viagem
        FOREIGN KEY (viagem_id)
        REFERENCES viagem (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_viagem_despesa_identificador_coletor
        UNIQUE (identificador_coletor)
);

CREATE INDEX ix_viagem_despesa_viagem_ocorrido
    ON viagem_despesa (viagem_id, ocorrido_em DESC NULLS LAST);

CREATE INDEX ix_viagem_despesa_tipo_ocorrido
    ON viagem_despesa (tipo, ocorrido_em DESC);

-- Fim da V005.
--
-- Observações de implementação:
--   - Atualizações posteriores da viagem usam UUID de operação próprio em
--     viagem_evento.identificador_coletor. O INSERT do evento e UPDATE da
--     viagem devem ocorrer na mesma transação da API.
--   - Eventos e despesas são registros imutáveis após inserção; proteções
--     específicas serão implementadas em V009/V010 e privilégios.
--   - Validade temporal de vínculo, autorização offline e alocações é
--     validada transacionalmente pela API.
--   - A coerência entre veículo físico e alocações simultâneas é validada
--     transacionalmente pela API.
--   - FKs compostas para alocações não são criadas aqui: pertencem à V007,
--     após as tabelas alocacao_caminhao e alocacao_reboque existirem.
--   - Índices compostos adicionais para as FKs de alocação, aprovados na
--     revisão global, pertencem à V008.
--
-- Não há ON DELETE CASCADE.
