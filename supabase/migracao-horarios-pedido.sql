-- Colunas de horário/cancelamento dos pedidos (existiam no projeto antigo, faltaram na instalação nova)
alter table pedidos add column if not exists pronto_em timestamptz;
alter table pedidos add column if not exists concluido_em timestamptz;
alter table pedidos add column if not exists cancelado_em timestamptz;
alter table pedidos add column if not exists motivo_cancelamento text;
notify pgrst, 'reload schema';
