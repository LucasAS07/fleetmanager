-- ============================================================================
-- FleetManager
-- Migration: V004__dispositivos.sql
-- PostgreSQL alvo: 18.7
--
-- Módulo 3 - Dispositivos e Autorização Offline
--
-- Ordem aprovada:
--   1. codigo_ativacao_dispositivo
--   2. dispositivo
--   3. autorizacao_offline
--   4. revogacao_autorizacao_offline
--
-- Dependências existentes:
--   - usuario (V002)
--
-- Observações:
--   - UUIDs são gerados pela FleetManager API.
--   - Hashes BYTEA são SHA-256/HMAC-SHA-256 com 32 bytes.
--   - O segredo HMAC do código de ativação nunca é armazenado no banco.
--   - Consumo do código, criação do dispositivo e revogações são operações
--     transacionais coordenadas pela API.
--   - Funções e triggers de ciclo de vida/imutabilidade pertencem à V009/V010.
--   - Não executar esta migration antes da revisão e aprovação explícita.
-- ============================================================================

-- 1. CODIGO_ATIVACAO_DISPOSITIVO
CREATE TABLE codigo_ativacao_dispositivo (
    id                  UUID            NOT NULL,
    usuario_id          UUID            NOT NULL,
    codigo_hash         BYTEA           NOT NULL,
    criado_em           TIMESTAMPTZ     NOT NULL,
    expira_em           TIMESTAMPTZ     NOT NULL,
    utilizado_em        TIMESTAMPTZ,
    tentativas          INTEGER         NOT NULL DEFAULT 0,
    limite_tentativas   INTEGER         NOT NULL DEFAULT 5,
    invalidado_em       TIMESTAMPTZ,
    motivo_invalidacao  TEXT,

    CONSTRAINT pk_codigo_ativacao_dispositivo
        PRIMARY KEY (id),

    CONSTRAINT fk_codigo_ativacao_dispositivo_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_codigo_ativacao_dispositivo_codigo_hash
        UNIQUE (codigo_hash),

    CONSTRAINT uq_codigo_ativacao_dispositivo_id_usuario
        UNIQUE (id, usuario_id),

    CONSTRAINT ck_codigo_ativacao_dispositivo_hash_tamanho
        CHECK (octet_length(codigo_hash) = 32),

    CONSTRAINT ck_codigo_ativacao_dispositivo_tentativas
        CHECK (tentativas >= 0),

    CONSTRAINT ck_codigo_ativacao_dispositivo_limite_tentativas
        CHECK (limite_tentativas > 0),

    CONSTRAINT ck_codigo_ativacao_dispositivo_tentativas_limite
        CHECK (tentativas <= limite_tentativas),

    CONSTRAINT ck_codigo_ativacao_dispositivo_validade
        CHECK (
            expira_em > criado_em
            AND expira_em = criado_em + INTERVAL '5 minutes'
        ),

    CONSTRAINT ck_codigo_ativacao_dispositivo_utilizado_periodo
        CHECK (
            utilizado_em IS NULL
            OR (
                utilizado_em >= criado_em
                AND utilizado_em < expira_em
            )
        ),

    CONSTRAINT ck_codigo_ativacao_dispositivo_invalidacao
        CHECK (
            (
                invalidado_em IS NULL
                AND motivo_invalidacao IS NULL
            )
            OR
            (
                invalidado_em IS NOT NULL
                AND invalidado_em >= criado_em
                AND motivo_invalidacao IS NOT NULL
                AND length(btrim(motivo_invalidacao)) > 0
            )
        ),

    CONSTRAINT ck_codigo_ativacao_dispositivo_ciclo
        CHECK (NOT (utilizado_em IS NOT NULL AND invalidado_em IS NOT NULL))
);

CREATE INDEX ix_codigo_ativacao_dispositivo_usuario_id
    ON codigo_ativacao_dispositivo (usuario_id);

CREATE UNIQUE INDEX uq_codigo_ativacao_dispositivo_pendente_usuario
    ON codigo_ativacao_dispositivo (usuario_id)
    WHERE utilizado_em IS NULL
      AND invalidado_em IS NULL;

-- 2. DISPOSITIVO
CREATE TABLE dispositivo (
    id                  UUID            NOT NULL,
    usuario_id          UUID            NOT NULL,
    codigo_ativacao_id  UUID            NOT NULL,
    nome_dispositivo    VARCHAR(100)    NOT NULL,
    credencial_hash     BYTEA           NOT NULL,
    status              VARCHAR(10)     NOT NULL,
    criado_em           TIMESTAMPTZ     NOT NULL,
    ultimo_acesso_em    TIMESTAMPTZ,
    revogado_em         TIMESTAMPTZ,
    motivo_revogacao    TEXT,

    CONSTRAINT pk_dispositivo
        PRIMARY KEY (id),

    CONSTRAINT fk_dispositivo_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_dispositivo_codigo_usuario
        FOREIGN KEY (codigo_ativacao_id, usuario_id)
        REFERENCES codigo_ativacao_dispositivo (id, usuario_id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_dispositivo_codigo_ativacao
        UNIQUE (codigo_ativacao_id),

    CONSTRAINT uq_dispositivo_credencial_hash
        UNIQUE (credencial_hash),

    CONSTRAINT uq_dispositivo_id_usuario
        UNIQUE (id, usuario_id),

    CONSTRAINT ck_dispositivo_nome_nao_vazio
        CHECK (length(btrim(nome_dispositivo)) > 0),

    CONSTRAINT ck_dispositivo_credencial_hash_tamanho
        CHECK (octet_length(credencial_hash) = 32),

    CONSTRAINT ck_dispositivo_status
        CHECK (status IN ('ATIVO', 'REVOGADO')),

    CONSTRAINT ck_dispositivo_estado_revogacao
        CHECK (
            (
                status = 'ATIVO'
                AND revogado_em IS NULL
                AND motivo_revogacao IS NULL
            )
            OR
            (
                status = 'REVOGADO'
                AND revogado_em IS NOT NULL
                AND motivo_revogacao IS NOT NULL
                AND length(btrim(motivo_revogacao)) > 0
            )
        )
);

CREATE INDEX ix_dispositivo_usuario_id
    ON dispositivo (usuario_id);

CREATE UNIQUE INDEX uq_dispositivo_ativo_usuario
    ON dispositivo (usuario_id)
    WHERE status = 'ATIVO';

-- 3. AUTORIZACAO_OFFLINE
CREATE TABLE autorizacao_offline (
    id                  UUID            NOT NULL,
    usuario_id          UUID            NOT NULL,
    dispositivo_id      UUID            NOT NULL,
    emitida_em          TIMESTAMPTZ     NOT NULL,
    expira_em           TIMESTAMPTZ     NOT NULL,
    contexto_autorizado JSONB           NOT NULL,
    hash_autorizacao    BYTEA           NOT NULL,
    kid                 VARCHAR(100)    NOT NULL,

    CONSTRAINT pk_autorizacao_offline
        PRIMARY KEY (id),

    CONSTRAINT fk_autorizacao_offline_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_autorizacao_offline_dispositivo_usuario
        FOREIGN KEY (dispositivo_id, usuario_id)
        REFERENCES dispositivo (id, usuario_id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_autorizacao_offline_hash
        UNIQUE (hash_autorizacao),

    CONSTRAINT ck_autorizacao_offline_validade
        CHECK (
            expira_em > emitida_em
            AND expira_em = emitida_em + INTERVAL '24 hours'
        ),

    CONSTRAINT ck_autorizacao_offline_contexto_objeto
        CHECK (jsonb_typeof(contexto_autorizado) = 'object'),

    CONSTRAINT ck_autorizacao_offline_hash_tamanho
        CHECK (octet_length(hash_autorizacao) = 32)
);

CREATE INDEX ix_autorizacao_offline_usuario_id
    ON autorizacao_offline (usuario_id);

CREATE INDEX ix_autorizacao_offline_dispositivo_id
    ON autorizacao_offline (dispositivo_id);

CREATE INDEX ix_autorizacao_offline_expira_em
    ON autorizacao_offline (expira_em);

-- 4. REVOGACAO_AUTORIZACAO_OFFLINE
CREATE TABLE revogacao_autorizacao_offline (
    id                      UUID            NOT NULL,
    autorizacao_offline_id  UUID            NOT NULL,
    revogado_por            UUID,
    revogado_em             TIMESTAMPTZ     NOT NULL,
    motivo                  TEXT            NOT NULL,
    origem                  VARCHAR(15)     NOT NULL,

    CONSTRAINT pk_revogacao_autorizacao_offline
        PRIMARY KEY (id),

    CONSTRAINT fk_revogacao_offline_autorizacao
        FOREIGN KEY (autorizacao_offline_id)
        REFERENCES autorizacao_offline (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_revogacao_offline_usuario
        FOREIGN KEY (revogado_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_revogacao_offline_autorizacao
        UNIQUE (autorizacao_offline_id),

    CONSTRAINT ck_revogacao_offline_origem
        CHECK (origem IN ('USUARIO', 'ADMINISTRADOR', 'SISTEMA')),

    CONSTRAINT ck_revogacao_offline_responsavel
        CHECK (
            (
                origem IN ('USUARIO', 'ADMINISTRADOR')
                AND revogado_por IS NOT NULL
            )
            OR
            (
                origem = 'SISTEMA'
                AND revogado_por IS NULL
            )
        ),

    CONSTRAINT ck_revogacao_offline_motivo
        CHECK (length(btrim(motivo)) > 0)
);

CREATE INDEX ix_revogacao_offline_revogado_por
    ON revogacao_autorizacao_offline (revogado_por);

CREATE INDEX ix_revogacao_offline_revogado_em
    ON revogacao_autorizacao_offline (revogado_em);

CREATE INDEX ix_revogacao_offline_origem
    ON revogacao_autorizacao_offline (origem);

-- Fim da V004.
--
-- Regras que permanecem para V009/V010 e/ou API:
--   - Código: consumo único, tentativas atômicas, invalidação ao atingir limite,
--     emissão de novo código invalidando o pendente anterior e bloqueio de linha.
--   - Consumo do código + criação do dispositivo na mesma transação.
--   - Dispositivo REVOGADO não pode voltar a ATIVO; identidade imutável.
--   - Autorização offline integralmente imutável após emissão.
--   - Revogação offline imutável após INSERT.
--   - Validação de origem/responsável da revogação por trigger.
--
-- Não há trigger nesta migration. Não há exclusão em cascata.
