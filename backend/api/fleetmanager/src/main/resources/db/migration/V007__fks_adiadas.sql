-- V007__fks_adiadas.sql
-- FleetManager | PostgreSQL 18.7
-- Inclusivamente as três FKs adiadas aprovadas para resolver a dependência
-- entre Módulo 4 (Viagens e Telemetria) e Módulo 5 (Frota e Quilometragem).
--
-- Pré-requisitos:
--   - V005: viagem.
--   - V006: alocacao_caminhao, alocacao_reboque e historico_quilometragem.
--
-- Escopo exclusivo desta migration:
--   1. viagem(alocacao_caminhao_id, vinculo_motorista_id)
--      -> alocacao_caminhao(id, vinculo_motorista_id)
--   2. viagem(alocacao_reboque_id, vinculo_motorista_id)
--      -> alocacao_reboque(id, vinculo_motorista_id)
--   3. historico_quilometragem.viagem_id -> viagem.id
--
-- MATCH SIMPLE é mantido nas FKs compostas (comportamento padrão do PostgreSQL),
-- preservando a nulabilidade aprovada das alocações opcionais.
-- Não inclui índices, CHECKs, UNIQUEs, EXCLUDE, funções ou triggers.

ALTER TABLE viagem
    ADD CONSTRAINT fk_viagem_alocacao_caminhao_vinculo
    FOREIGN KEY (alocacao_caminhao_id, vinculo_motorista_id)
    REFERENCES alocacao_caminhao (id, vinculo_motorista_id)
    MATCH SIMPLE
    ON DELETE RESTRICT;

ALTER TABLE viagem
    ADD CONSTRAINT fk_viagem_alocacao_reboque_vinculo
    FOREIGN KEY (alocacao_reboque_id, vinculo_motorista_id)
    REFERENCES alocacao_reboque (id, vinculo_motorista_id)
    MATCH SIMPLE
    ON DELETE RESTRICT;

ALTER TABLE historico_quilometragem
    ADD CONSTRAINT fk_historico_quilometragem_viagem
    FOREIGN KEY (viagem_id)
    REFERENCES viagem (id)
    ON DELETE RESTRICT;
