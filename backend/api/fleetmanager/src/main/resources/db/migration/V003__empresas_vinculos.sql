-- ============================================================================
-- FleetManager
-- Migration: V003__empresas_vinculos.sql
-- PostgreSQL alvo: 18.7
--
-- Escopo:
--   Criação das oito tabelas do Módulo 2 - Empresas e Vínculos.
--
-- Ordem aprovada:
--   1. empresa
--   2. empresa_usuario
--   3. solicitacao_vinculo
--   4. vinculo_motorista
--   5. historico_empresa
--   6. historico_bloqueio_empresa
--   7. historico_papel_empresa
--   8. historico_vinculo_empresa
--
-- Observações:
--   - UUIDs são gerados pela FleetManager API.
--   - Timestamps de criação/auditoria usam CURRENT_TIMESTAMP no PostgreSQL.
--   - atualizado_em é responsabilidade da API nas entidades correspondentes.
--   - Histórico não possui ON DELETE CASCADE.
--   - Funções e triggers de auditoria/proteção pertencem às V009/V010.
--   - Regras globais que dependem de múltiplas linhas permanecem transacionais
--     na API e/ou serão protegidas pelas funções/triggers aprovadas.
--   - Não executar esta migration automaticamente nesta entrega.
-- ============================================================================

-- 1. EMPRESA
CREATE TABLE empresa (
    id              UUID            NOT NULL,
    codigo_publico  VARCHAR(10)     NOT NULL,
    nome            VARCHAR(120)    NOT NULL,
    nome_normalizado VARCHAR(120)   NOT NULL,
    descricao       VARCHAR(1000),
    email_contato   VARCHAR(254),
    telefone        VARCHAR(20),
    logo_key        VARCHAR(500),
    status          VARCHAR(10)     NOT NULL,
    criado_em       TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em   TIMESTAMPTZ     NOT NULL,

    CONSTRAINT pk_empresa
        PRIMARY KEY (id),

    CONSTRAINT uq_empresa_codigo_publico
        UNIQUE (codigo_publico),

    CONSTRAINT uq_empresa_nome_normalizado
        UNIQUE (nome_normalizado),

    CONSTRAINT ck_empresa_codigo_publico_formato
        CHECK (
            codigo_publico LIKE 'EMP-%'
            AND length(codigo_publico) = 10
        ),

    CONSTRAINT ck_empresa_nome_nao_vazio
        CHECK (length(btrim(nome)) > 0),

    CONSTRAINT ck_empresa_nome_normalizado_nao_vazio
        CHECK (length(btrim(nome_normalizado)) > 0),

    CONSTRAINT ck_empresa_status
        CHECK (status IN ('ATIVA', 'INATIVA', 'BLOQUEADA'))
);

-- 2. EMPRESA_USUARIO
CREATE TABLE empresa_usuario (
    id              UUID            NOT NULL,
    empresa_id      UUID            NOT NULL,
    usuario_id      UUID            NOT NULL,
    papel           VARCHAR(15)     NOT NULL,
    criado_em       TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em   TIMESTAMPTZ     NOT NULL,

    CONSTRAINT pk_empresa_usuario
        PRIMARY KEY (id),

    CONSTRAINT fk_empresa_usuario_empresa
        FOREIGN KEY (empresa_id)
        REFERENCES empresa (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_empresa_usuario_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_empresa_usuario_empresa_usuario
        UNIQUE (empresa_id, usuario_id),

    CONSTRAINT ck_empresa_usuario_papel
        CHECK (papel IN ('ADMIN', 'OPERADOR', 'FUNCIONARIO'))
);

CREATE INDEX ix_empresa_usuario_usuario_id
    ON empresa_usuario (usuario_id);

-- 3. SOLICITACAO_VINCULO
CREATE TABLE solicitacao_vinculo (
    id                          UUID            NOT NULL,
    usuario_id                  UUID            NOT NULL,
    empresa_id                  UUID            NOT NULL,
    status                      VARCHAR(10)     NOT NULL,
    criado_em                   TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    decidido_por                UUID,
    decidido_em                 TIMESTAMPTZ,
    justificativa_decisao       TEXT,
    cancelado_em                TIMESTAMPTZ,
    justificativa_cancelamento  TEXT,

    CONSTRAINT pk_solicitacao_vinculo
        PRIMARY KEY (id),

    CONSTRAINT fk_solicitacao_vinculo_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_solicitacao_vinculo_empresa
        FOREIGN KEY (empresa_id)
        REFERENCES empresa (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_solicitacao_vinculo_decidido_por
        FOREIGN KEY (decidido_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_solicitacao_vinculo_status
        CHECK (status IN ('PENDENTE', 'ACEITA', 'RECUSADA', 'CANCELADA')),

    CONSTRAINT ck_solicitacao_vinculo_estado
        CHECK (
            (
                status = 'PENDENTE'
                AND decidido_por IS NULL
                AND decidido_em IS NULL
                AND cancelado_em IS NULL
            )
            OR
            (
                status IN ('ACEITA', 'RECUSADA')
                AND decidido_por IS NOT NULL
                AND decidido_em IS NOT NULL
                AND cancelado_em IS NULL
            )
            OR
            (
                status = 'CANCELADA'
                AND decidido_por IS NULL
                AND decidido_em IS NULL
                AND cancelado_em IS NOT NULL
            )
        )
);

CREATE INDEX ix_solicitacao_vinculo_usuario_id
    ON solicitacao_vinculo (usuario_id);

CREATE INDEX ix_solicitacao_vinculo_empresa_id
    ON solicitacao_vinculo (empresa_id);

CREATE INDEX ix_solicitacao_vinculo_decidido_por
    ON solicitacao_vinculo (decidido_por);

CREATE UNIQUE INDEX uq_solicitacao_vinculo_pendente_usuario
    ON solicitacao_vinculo (usuario_id)
    WHERE status = 'PENDENTE';

CREATE INDEX ix_solicitacao_vinculo_pendente_empresa
    ON solicitacao_vinculo (empresa_id)
    WHERE status = 'PENDENTE';

-- 4. VINCULO_MOTORISTA
CREATE TABLE vinculo_motorista (
    id                  UUID            NOT NULL,
    empresa_usuario_id  UUID            NOT NULL,
    status              VARCHAR(10)     NOT NULL,
    inicio_em           TIMESTAMPTZ     NOT NULL,
    encerrado_em        TIMESTAMPTZ,
    encerrado_por       UUID,
    motivo_encerramento VARCHAR(30),
    justificativa       TEXT,
    criado_em           TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_vinculo_motorista
        PRIMARY KEY (id),

    CONSTRAINT fk_vinculo_motorista_empresa_usuario
        FOREIGN KEY (empresa_usuario_id)
        REFERENCES empresa_usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_vinculo_motorista_encerrado_por
        FOREIGN KEY (encerrado_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_vinculo_motorista_status
        CHECK (status IN ('ATIVO', 'SUSPENSO', 'ENCERRADO')),

    CONSTRAINT ck_vinculo_motorista_encerramento
        CHECK (
            (
                status IN ('ATIVO', 'SUSPENSO')
                AND encerrado_em IS NULL
            )
            OR
            (
                status = 'ENCERRADO'
                AND encerrado_em IS NOT NULL
                AND encerrado_em > inicio_em
            )
        )
);

CREATE INDEX ix_vinculo_motorista_empresa_usuario_id
    ON vinculo_motorista (empresa_usuario_id);

CREATE INDEX ix_vinculo_motorista_encerrado_por
    ON vinculo_motorista (encerrado_por);

CREATE UNIQUE INDEX uq_vinculo_motorista_ativo_associacao
    ON vinculo_motorista (empresa_usuario_id)
    WHERE status = 'ATIVO';

-- 5. HISTORICO_EMPRESA
CREATE TABLE historico_empresa (
    id              UUID            NOT NULL,
    empresa_id      UUID            NOT NULL,
    campo_alterado  VARCHAR(50)     NOT NULL,
    valor_anterior  TEXT,
    valor_novo      TEXT,
    alterado_por    UUID            NOT NULL,
    alterado_em     TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_historico_empresa
        PRIMARY KEY (id),

    CONSTRAINT fk_historico_empresa_empresa
        FOREIGN KEY (empresa_id)
        REFERENCES empresa (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_historico_empresa_alterado_por
        FOREIGN KEY (alterado_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_historico_empresa_campo
        CHECK (
            campo_alterado IN (
                'NOME',
                'DESCRICAO',
                'EMAIL_CONTATO',
                'TELEFONE',
                'LOGO_KEY',
                'STATUS'
            )
        )
);

CREATE INDEX ix_historico_empresa_empresa_id
    ON historico_empresa (empresa_id);

CREATE INDEX ix_historico_empresa_alterado_por
    ON historico_empresa (alterado_por);

CREATE INDEX ix_historico_empresa_alterado_em
    ON historico_empresa (alterado_em);

-- 6. HISTORICO_BLOQUEIO_EMPRESA
CREATE TABLE historico_bloqueio_empresa (
    id              UUID            NOT NULL,
    empresa_id      UUID            NOT NULL,
    acao            VARCHAR(15)     NOT NULL,
    motivo          TEXT            NOT NULL,
    realizado_por   UUID,
    realizado_em    TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_historico_bloqueio_empresa
        PRIMARY KEY (id),

    CONSTRAINT fk_historico_bloqueio_empresa_empresa
        FOREIGN KEY (empresa_id)
        REFERENCES empresa (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_historico_bloqueio_empresa_realizado_por
        FOREIGN KEY (realizado_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_historico_bloqueio_empresa_acao
        CHECK (acao IN ('BLOQUEIO', 'DESBLOQUEIO')),

    CONSTRAINT ck_historico_bloqueio_empresa_motivo
        CHECK (length(btrim(motivo)) > 0)
);

CREATE INDEX ix_historico_bloqueio_empresa_empresa_id
    ON historico_bloqueio_empresa (empresa_id);

CREATE INDEX ix_historico_bloqueio_empresa_realizado_por
    ON historico_bloqueio_empresa (realizado_por);

CREATE INDEX ix_historico_bloqueio_empresa_realizado_em
    ON historico_bloqueio_empresa (realizado_em);

-- 7. HISTORICO_PAPEL_EMPRESA
CREATE TABLE historico_papel_empresa (
    id                  UUID            NOT NULL,
    empresa_usuario_id  UUID            NOT NULL,
    papel_anterior      VARCHAR(15)     NOT NULL,
    papel_novo          VARCHAR(15)     NOT NULL,
    alterado_por        UUID            NOT NULL,
    alterado_em         TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_historico_papel_empresa
        PRIMARY KEY (id),

    CONSTRAINT fk_historico_papel_empresa_empresa_usuario
        FOREIGN KEY (empresa_usuario_id)
        REFERENCES empresa_usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_historico_papel_empresa_alterado_por
        FOREIGN KEY (alterado_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_historico_papel_empresa_papel_anterior
        CHECK (papel_anterior IN ('ADMIN', 'OPERADOR', 'FUNCIONARIO')),

    CONSTRAINT ck_historico_papel_empresa_papel_novo
        CHECK (papel_novo IN ('ADMIN', 'OPERADOR', 'FUNCIONARIO')),

    CONSTRAINT ck_historico_papel_empresa_papeis_diferentes
        CHECK (papel_anterior <> papel_novo)
);

CREATE INDEX ix_historico_papel_empresa_empresa_usuario_id
    ON historico_papel_empresa (empresa_usuario_id);

CREATE INDEX ix_historico_papel_empresa_alterado_por
    ON historico_papel_empresa (alterado_por);

CREATE INDEX ix_historico_papel_empresa_alterado_em
    ON historico_papel_empresa (alterado_em);

-- 8. HISTORICO_VINCULO_EMPRESA
CREATE TABLE historico_vinculo_empresa (
    id                  UUID            NOT NULL,
    vinculo_motorista_id UUID           NOT NULL,
    status_anterior     VARCHAR(10)     NOT NULL,
    status_novo         VARCHAR(10)     NOT NULL,
    motivo              TEXT            NOT NULL,
    alterado_por        UUID,
    alterado_em         TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_historico_vinculo_empresa
        PRIMARY KEY (id),

    CONSTRAINT fk_historico_vinculo_empresa_vinculo
        FOREIGN KEY (vinculo_motorista_id)
        REFERENCES vinculo_motorista (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_historico_vinculo_empresa_alterado_por
        FOREIGN KEY (alterado_por)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_historico_vinculo_empresa_status_anterior
        CHECK (status_anterior IN ('ATIVO', 'SUSPENSO', 'ENCERRADO')),

    CONSTRAINT ck_historico_vinculo_empresa_status_novo
        CHECK (status_novo IN ('ATIVO', 'SUSPENSO', 'ENCERRADO')),

    CONSTRAINT ck_historico_vinculo_empresa_status_diferentes
        CHECK (status_anterior <> status_novo),

    CONSTRAINT ck_historico_vinculo_empresa_transicao
        CHECK (
            (status_anterior = 'ATIVO' AND status_novo IN ('SUSPENSO', 'ENCERRADO'))
            OR
            (status_anterior = 'SUSPENSO' AND status_novo IN ('ATIVO', 'ENCERRADO'))
        ),

    CONSTRAINT ck_historico_vinculo_empresa_motivo
        CHECK (length(btrim(motivo)) > 0)
);

CREATE INDEX ix_historico_vinculo_empresa_vinculo_id
    ON historico_vinculo_empresa (vinculo_motorista_id);

CREATE INDEX ix_historico_vinculo_empresa_alterado_por
    ON historico_vinculo_empresa (alterado_por);

CREATE INDEX ix_historico_vinculo_empresa_alterado_em
    ON historico_vinculo_empresa (alterado_em);

-- Fim da V003.
-- As funções/triggers de auditoria, proteção de históricos e validação da
-- correspondência entre transições e históricos serão implementadas em V009/V010.
-- A regra de um único vínculo ativo global por usuário e a proteção do último
-- ADMIN são garantidas pela API em transações com bloqueio das linhas-pai.
