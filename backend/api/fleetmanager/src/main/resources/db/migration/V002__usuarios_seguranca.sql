-- ============================================================================
-- FleetManager
-- Migration: V002__usuarios_seguranca.sql
-- PostgreSQL alvo: 18.7
--
-- Escopo:
--   Criação das oito tabelas do Módulo 1 - Usuários e Segurança.
--
-- Ordem aprovada:
--   1. usuario
--   2. usuario_seguranca
--   3. usuario_email
--   4. sessao_usuario
--   5. historico_login
--   6. token_recuperacao_senha
--   7. token_verificacao_email
--   8. historico_refresh_token
--
-- Observações:
--   - UUIDs são gerados pela FleetManager API.
--   - Timestamps de criação usam CURRENT_TIMESTAMP no PostgreSQL.
--   - atualizado_em de usuario e usuario_seguranca é responsabilidade da API.
--   - Funções e triggers pertencem às migrations V009/V010.
--   - A validação diferida de exatamente um e-mail PRINCIPAL e a existência
--     obrigatória de usuario_seguranca serão implementadas posteriormente.
--   - Esta migration não deve ser executada automaticamente nesta entrega.
-- ============================================================================

-- 1. USUARIO
CREATE TABLE usuario (
    id                  UUID            NOT NULL,
    codigo_publico      VARCHAR(13)     NOT NULL,
    nome                VARCHAR(150)    NOT NULL,
    nickname            VARCHAR(50)     NOT NULL,
    sobre_mim           VARCHAR(500),
    pais_codigo         VARCHAR(2)      NOT NULL,
    foto_perfil_chave   VARCHAR(500),
    email_verificado_em TIMESTAMPTZ,
    status              VARCHAR(10)     NOT NULL,
    criado_em           TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em       TIMESTAMPTZ     NOT NULL,

    CONSTRAINT pk_usuario
        PRIMARY KEY (id),

    CONSTRAINT uq_usuario_codigo_publico
        UNIQUE (codigo_publico),

    CONSTRAINT ck_usuario_codigo_publico_formato
        CHECK (codigo_publico ~ '^FM-[A-HJ-NP-Z2-9]{10}$'),

    CONSTRAINT ck_usuario_nome_nao_vazio
        CHECK (length(btrim(nome)) > 0),

    CONSTRAINT ck_usuario_nickname_nao_vazio
        CHECK (length(btrim(nickname)) > 0),

    CONSTRAINT ck_usuario_pais_codigo
        CHECK (pais_codigo ~ '^[A-Z]{2}$'),

    CONSTRAINT ck_usuario_status
        CHECK (status IN ('ATIVO', 'INATIVO', 'BLOQUEADO'))
);

-- 2. USUARIO_SEGURANCA
CREATE TABLE usuario_seguranca (
    usuario_id              UUID            NOT NULL,
    senha_hash              VARCHAR(255)    NOT NULL,
    tentativas_falhas       INTEGER         NOT NULL DEFAULT 0,
    nivel_bloqueio          SMALLINT        NOT NULL DEFAULT 0,
    bloqueado_ate           TIMESTAMPTZ,
    ultima_falha_login_em   TIMESTAMPTZ,
    senha_alterada_em       TIMESTAMPTZ     NOT NULL,
    atualizado_em           TIMESTAMPTZ     NOT NULL,

    CONSTRAINT pk_usuario_seguranca
        PRIMARY KEY (usuario_id),

    CONSTRAINT fk_usuario_seguranca_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_usuario_seguranca_tentativas
        CHECK (tentativas_falhas BETWEEN 0 AND 4),

    CONSTRAINT ck_usuario_seguranca_nivel_bloqueio
        CHECK (nivel_bloqueio BETWEEN 0 AND 3),

    CONSTRAINT ck_usuario_seguranca_ultima_falha
        CHECK (
            tentativas_falhas = 0
            OR ultima_falha_login_em IS NOT NULL
        ),

    CONSTRAINT ck_usuario_seguranca_bloqueio
        CHECK (
            bloqueado_ate IS NULL
            OR (
                nivel_bloqueio > 0
                AND tentativas_falhas = 0
                AND ultima_falha_login_em IS NOT NULL
                AND bloqueado_ate > ultima_falha_login_em
            )
        )
);

-- 3. USUARIO_EMAIL
CREATE TABLE usuario_email (
    id          UUID            NOT NULL,
    usuario_id  UUID            NOT NULL,
    email       VARCHAR(254)    NOT NULL,
    tipo        VARCHAR(10)     NOT NULL,
    criado_em   TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_usuario_email
        PRIMARY KEY (id),

    CONSTRAINT fk_usuario_email_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_usuario_email_email
        UNIQUE (email),

    CONSTRAINT ck_usuario_email_formato_basico
        CHECK (
            email = lower(email)
            AND email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
        ),

    CONSTRAINT ck_usuario_email_tipo
        CHECK (tipo IN ('PRINCIPAL', 'PENDENTE'))
);

CREATE UNIQUE INDEX uq_usuario_email_principal
    ON usuario_email (usuario_id)
    WHERE tipo = 'PRINCIPAL';

CREATE UNIQUE INDEX uq_usuario_email_pendente
    ON usuario_email (usuario_id)
    WHERE tipo = 'PENDENTE';

-- 4. SESSAO_USUARIO
CREATE TABLE sessao_usuario (
    id                  UUID            NOT NULL,
    usuario_id          UUID            NOT NULL,
    criado_em           TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ultimo_acesso_em    TIMESTAMPTZ     NOT NULL,
    expira_em            TIMESTAMPTZ     NOT NULL,
    expira_absoluto_em  TIMESTAMPTZ     NOT NULL,
    revogado_em         TIMESTAMPTZ,
    motivo_revogacao    VARCHAR(30),
    nome_dispositivo    VARCHAR(100),
    user_agent          TEXT,
    ip_criacao          INET,

    CONSTRAINT pk_sessao_usuario
        PRIMARY KEY (id),

    CONSTRAINT fk_sessao_usuario_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_sessao_usuario_expira_posterior_criacao
        CHECK (expira_em > criado_em),

    CONSTRAINT ck_sessao_usuario_expira_absoluto_posterior_criacao
        CHECK (expira_absoluto_em > criado_em),

    CONSTRAINT ck_sessao_usuario_ultimo_acesso
        CHECK (ultimo_acesso_em >= criado_em),

    CONSTRAINT ck_sessao_usuario_expira_posterior_acesso
        CHECK (expira_em > ultimo_acesso_em),

    CONSTRAINT ck_sessao_usuario_expira_absoluto
        CHECK (expira_em <= expira_absoluto_em),

    CONSTRAINT ck_sessao_usuario_limite_deslizante
        CHECK (expira_em <= ultimo_acesso_em + INTERVAL '30 days'),

    CONSTRAINT ck_sessao_usuario_limite_absoluto
        CHECK (expira_absoluto_em <= criado_em + INTERVAL '90 days'),

    CONSTRAINT ck_sessao_usuario_motivo_revogacao
        CHECK (
            motivo_revogacao IS NULL
            OR motivo_revogacao IN (
                'LOGOUT',
                'LOGOUT_GLOBAL',
                'SENHA_ALTERADA',
                'CONTA_DESATIVADA',
                'TOKEN_REUTILIZADO'
            )
        ),

    CONSTRAINT ck_sessao_usuario_revogacao_completa
        CHECK (
            (revogado_em IS NULL AND motivo_revogacao IS NULL)
            OR
            (revogado_em IS NOT NULL AND motivo_revogacao IS NOT NULL)
        )
);

CREATE INDEX ix_sessao_usuario_usuario_id
    ON sessao_usuario (usuario_id);

CREATE INDEX ix_sessao_usuario_ativas
    ON sessao_usuario (usuario_id)
    WHERE revogado_em IS NULL;

-- 5. HISTORICO_LOGIN
CREATE TABLE historico_login (
    id              UUID            NOT NULL,
    usuario_id      UUID,
    email_hash      VARCHAR(64)     NOT NULL,
    ip_origem       INET,
    user_agent      TEXT,
    sucesso         BOOLEAN         NOT NULL,
    motivo_falha    VARCHAR(40),
    criado_em       TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_historico_login
        PRIMARY KEY (id),

    CONSTRAINT fk_historico_login_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_historico_login_email_hash
        CHECK (email_hash ~ '^[0-9A-Fa-f]{64}$'),

    CONSTRAINT ck_historico_login_resultado
        CHECK (
            (sucesso = TRUE AND motivo_falha IS NULL)
            OR
            (
                sucesso = FALSE
                AND motivo_falha IN (
                    'EMAIL_NAO_ENCONTRADO',
                    'SENHA_INCORRETA',
                    'CONTA_INATIVA',
                    'CONTA_BLOQUEADA',
                    'SESSAO_BLOQUEADA',
                    'EMAIL_NAO_VERIFICADO'
                )
            )
        )
);

CREATE INDEX ix_historico_login_usuario_id
    ON historico_login (usuario_id);

CREATE INDEX ix_historico_login_criado_em
    ON historico_login (criado_em);

CREATE INDEX ix_historico_login_email_hash_criado_em
    ON historico_login (email_hash, criado_em);

-- 6. TOKEN_RECUPERACAO_SENHA
CREATE TABLE token_recuperacao_senha (
    id              UUID            NOT NULL,
    usuario_id      UUID            NOT NULL,
    token_hash      VARCHAR(64)     NOT NULL,
    criado_em       TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expira_em       TIMESTAMPTZ     NOT NULL,
    utilizado_em    TIMESTAMPTZ,
    revogado_em     TIMESTAMPTZ,

    CONSTRAINT pk_token_recuperacao_senha
        PRIMARY KEY (id),

    CONSTRAINT fk_token_recuperacao_senha_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_token_recuperacao_senha_hash
        UNIQUE (token_hash),

    CONSTRAINT ck_token_recuperacao_senha_hash
        CHECK (token_hash ~ '^[0-9A-Fa-f]{64}$'),

    CONSTRAINT ck_token_recuperacao_senha_expiracao
        CHECK (expira_em > criado_em),

    CONSTRAINT ck_token_recuperacao_senha_ciclo
        CHECK (NOT (utilizado_em IS NOT NULL AND revogado_em IS NOT NULL))
);

CREATE INDEX ix_token_recuperacao_senha_usuario_id
    ON token_recuperacao_senha (usuario_id);

CREATE UNIQUE INDEX uq_token_recuperacao_senha_ativo_usuario
    ON token_recuperacao_senha (usuario_id)
    WHERE utilizado_em IS NULL
      AND revogado_em IS NULL;

-- 7. TOKEN_VERIFICACAO_EMAIL
CREATE TABLE token_verificacao_email (
    id              UUID            NOT NULL,
    usuario_id      UUID            NOT NULL,
    token_hash      VARCHAR(64)     NOT NULL,
    email_destino   VARCHAR(254)    NOT NULL,
    finalidade      VARCHAR(20)     NOT NULL,
    criado_em       TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expira_em       TIMESTAMPTZ     NOT NULL,
    utilizado_em    TIMESTAMPTZ,
    revogado_em     TIMESTAMPTZ,

    CONSTRAINT pk_token_verificacao_email
        PRIMARY KEY (id),

    CONSTRAINT fk_token_verificacao_email_usuario
        FOREIGN KEY (usuario_id)
        REFERENCES usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_token_verificacao_email_hash
        UNIQUE (token_hash),

    CONSTRAINT ck_token_verificacao_email_hash
        CHECK (token_hash ~ '^[0-9A-Fa-f]{64}$'),

    CONSTRAINT ck_token_verificacao_email_destino
        CHECK (
            length(btrim(email_destino)) > 0
            AND email_destino = lower(email_destino)
        ),

    CONSTRAINT ck_token_verificacao_email_finalidade
        CHECK (finalidade IN ('CADASTRO', 'ALTERACAO_EMAIL')),

    CONSTRAINT ck_token_verificacao_email_expiracao
        CHECK (expira_em > criado_em),

    CONSTRAINT ck_token_verificacao_email_ciclo
        CHECK (NOT (utilizado_em IS NOT NULL AND revogado_em IS NOT NULL))
);

CREATE INDEX ix_token_verificacao_email_usuario_id
    ON token_verificacao_email (usuario_id);

CREATE INDEX ix_token_verificacao_email_email_destino
    ON token_verificacao_email (email_destino);

CREATE UNIQUE INDEX uq_token_verificacao_email_ativo_usuario
    ON token_verificacao_email (usuario_id)
    WHERE utilizado_em IS NULL
      AND revogado_em IS NULL;

-- 8. HISTORICO_REFRESH_TOKEN
CREATE TABLE historico_refresh_token (
    id                  UUID            NOT NULL,
    sessao_usuario_id   UUID            NOT NULL,
    token_hash          VARCHAR(255)    NOT NULL,
    criado_em           TIMESTAMPTZ     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expira_em           TIMESTAMPTZ     NOT NULL,
    utilizado_em        TIMESTAMPTZ,
    revogado_em         TIMESTAMPTZ,
    substituido_por_id  UUID,

    CONSTRAINT pk_historico_refresh_token
        PRIMARY KEY (id),

    CONSTRAINT uq_historico_refresh_token_id_sessao
        UNIQUE (id, sessao_usuario_id),

    CONSTRAINT fk_historico_refresh_token_sessao
        FOREIGN KEY (sessao_usuario_id)
        REFERENCES sessao_usuario (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_historico_refresh_token_sucessor_mesma_sessao
        FOREIGN KEY (substituido_por_id, sessao_usuario_id)
        REFERENCES historico_refresh_token (id, sessao_usuario_id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_historico_refresh_token_hash
        UNIQUE (token_hash),

    CONSTRAINT ck_historico_refresh_token_expiracao
        CHECK (expira_em > criado_em),

    CONSTRAINT ck_historico_refresh_token_nao_autorreferente
        CHECK (substituido_por_id IS NULL OR substituido_por_id <> id),

    CONSTRAINT ck_historico_refresh_token_ciclo
        CHECK (NOT (utilizado_em IS NOT NULL AND revogado_em IS NOT NULL))
);

CREATE INDEX ix_historico_refresh_token_sessao_usuario_id
    ON historico_refresh_token (sessao_usuario_id);

CREATE UNIQUE INDEX uq_historico_refresh_token_predecessor
    ON historico_refresh_token (substituido_por_id)
    WHERE substituido_por_id IS NOT NULL;

CREATE UNIQUE INDEX uq_historico_refresh_token_atual_sessao
    ON historico_refresh_token (sessao_usuario_id)
    WHERE utilizado_em IS NULL
      AND revogado_em IS NULL;

-- Fim da V002.
-- As garantias que dependem de funções/triggers (cadeia sem ciclos, exatamente
-- um e-mail principal, usuario_seguranca obrigatório, proteção de históricos
-- e ciclo de vida dos tokens) serão implementadas nas migrations V009/V010.
