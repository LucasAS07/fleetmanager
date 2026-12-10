-- ============================================================================
-- FleetManager
-- Migration: V001__estrutura_inicial.sql
-- PostgreSQL alvo: 18.7
--
-- Objetivo:
--   Habilitar a extensão btree_gist, necessária às EXCLUDE constraints
--   temporais das tabelas de alocação de caminhões e reboques (V006).
--
-- Observações:
--   - Esta migration não cria tabelas nem altera dados de negócio.
--   - A extensão é instalada no banco utilizado pelo Flyway.
--   - A execução requer que o usuário de banco utilizado pelo Flyway tenha
--     permissão para criar a extensão.
--   - Não executar esta migration automaticamente como parte desta entrega.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS btree_gist;
