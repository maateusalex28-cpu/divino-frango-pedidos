-- ==========================================================================
-- INSTALAÇÃO COMPLETA do banco do Divino Frango, para um projeto Supabase NOVO e vazio.
-- Antes: crie seu usuário em Authentication -> Users -> Add user (ele vira administrador).
-- Depois: SQL Editor -> New query -> cole TUDO -> Run.
-- ==========================================================================


-- ########## schema.sql ##########
-- Divino Frango — Pedidos (projeto independente)
-- Cole este arquivo inteiro no SQL Editor do seu NOVO projeto Supabase e execute (Run).

create extension if not exists "pgcrypto";

-- ---------- cardápio público (o que o cliente vê no site de pedidos) ----------
create table if not exists cardapio (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  descricao text,
  preco numeric(12,2) not null,
  foto_url text,
  categoria text,
  disponivel boolean not null default true,
  estoque integer,  -- deixe vazio (null) para estoque ilimitado
  created_at timestamptz not null default now()
);

-- ---------- pedidos feitos pelos clientes no site público ----------
create table if not exists pedidos (
  id uuid primary key default gen_random_uuid(),
  cliente_nome text not null,
  cliente_telefone text not null,
  tipo_entrega text not null,       -- 'retirada' ou 'entrega'
  cep text,
  endereco text,
  bairro text,
  referencia text,
  forma_pagamento text not null,
  precisa_troco boolean not null default false,
  troco_para numeric(12,2),
  itens jsonb not null default '[]'::jsonb,  -- [{nome, preco, qtd}, ...]
  subtotal numeric(12,2),
  taxa_entrega numeric(12,2) not null default 0,
  cupom_codigo text,
  desconto numeric(12,2) not null default 0,
  total numeric(12,2) not null,
  observacao text,
  status text not null default 'pendente',   -- pendente | aceito | preparando | pronto | concluido | recusado
  created_at timestamptz not null default now()
);
create index if not exists pedidos_status_idx on pedidos (status);
create index if not exists pedidos_created_idx on pedidos (created_at);

-- ---------- cupons de desconto ----------
create table if not exists cupons (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  tipo text not null,              -- percentual | valor
  valor numeric(12,2) not null,
  ativo boolean not null default true,
  validade date,
  usos_maximos integer,
  usos_atual integer not null default 0,
  created_at timestamptz not null default now()
);

-- ---------- configurações do sistema (taxa de entrega, horário de funcionamento) ----------
create table if not exists configuracoes (
  id int primary key default 1,
  taxa_entrega numeric(12,2) not null default 0,
  horarios jsonb not null default '{
    "0": {"aberto": true,  "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"},
    "1": {"aberto": false, "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"},
    "2": {"aberto": false, "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"},
    "3": {"aberto": false, "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"},
    "4": {"aberto": false, "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"},
    "5": {"aberto": false, "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"},
    "6": {"aberto": true,  "abre": "08:00", "fecha": "14:00", "entregaAbre": "11:00", "entregaFecha": "14:00"}
  }'::jsonb,
  updated_at timestamptz not null default now()
);
insert into configuracoes (id, taxa_entrega) values (1, 0) on conflict (id) do nothing;

-- habilita o Supabase Realtime para a tabela de pedidos (o painel avisa na hora, com som)
alter publication supabase_realtime add table pedidos;

-- ---------- segurança (RLS) ----------
-- O cliente (site público) só pode LER o cardápio/configurações e CRIAR pedidos.
-- Só quem estiver logado (login criado no painel /admin) pode alterar cardápio,
-- configurações, status de pedidos, e usar o Caixa. Veja o passo "Criar o login
-- do admin" no README para criar seu usuário e senha.
alter table cardapio enable row level security;
alter table pedidos enable row level security;
alter table configuracoes enable row level security;
alter table cupons enable row level security;

create policy "cardapio leitura publica" on cardapio for select using (true);
create policy "cardapio escrita autenticada" on cardapio for insert with check (auth.role() = 'authenticated');
create policy "cardapio update autenticada" on cardapio for update using (auth.role() = 'authenticated');
create policy "cardapio delete autenticada" on cardapio for delete using (auth.role() = 'authenticated');

-- leitura só pelo painel; o cliente vê o status do próprio pedido pela função status_pedido (abaixo)
create policy "pedidos leitura autenticada" on pedidos for select using (auth.role() = 'authenticated');
create policy "pedidos insercao publica" on pedidos for insert with check (true);
create policy "pedidos update autenticada" on pedidos for update using (auth.role() = 'authenticated');

create policy "configuracoes leitura publica" on configuracoes for select using (true);
create policy "configuracoes update autenticada" on configuracoes for update using (auth.role() = 'authenticated');

create policy "cupons leitura publica" on cupons for select using (true);
create policy "cupons escrita autenticada" on cupons for insert with check (auth.role() = 'authenticated');
create policy "cupons update autenticada" on cupons for update using (auth.role() = 'authenticated');
create policy "cupons delete autenticada" on cupons for delete using (auth.role() = 'authenticated');

-- ---------- funções seguras chamadas pelo site público ----------
-- Diminuem o estoque e contam o uso de cupom sem dar ao site público acesso
-- de escrita direto nas tabelas (só essas duas ações pontuais são permitidas).
create or replace function decrementar_estoque(p_item_id uuid, p_quantidade int)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update cardapio
  set estoque = greatest(estoque - p_quantidade, 0)
  where id = p_item_id and estoque is not null;
end;
$$;
grant execute on function decrementar_estoque(uuid, int) to anon, authenticated;

create or replace function usar_cupom(p_codigo text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update cupons
  set usos_atual = usos_atual + 1
  where lower(codigo) = lower(p_codigo);
end;
$$;
grant execute on function usar_cupom(text) to anon, authenticated;

-- ---------- espaço de armazenamento das fotos do cardápio ----------
insert into storage.buckets (id, name, public)
values ('cardapio', 'cardapio', true)
on conflict (id) do nothing;

create policy "cardapio foto leitura publica" on storage.objects for select using (bucket_id = 'cardapio');
create policy "cardapio foto upload autenticada" on storage.objects for insert with check (bucket_id = 'cardapio' and auth.role() = 'authenticated');
create policy "cardapio foto update autenticada" on storage.objects for update using (bucket_id = 'cardapio' and auth.role() = 'authenticated');
create policy "cardapio foto delete autenticada" on storage.objects for delete using (bucket_id = 'cardapio' and auth.role() = 'authenticated');

-- ---------- caixa: turnos de abertura/fechamento e movimentações financeiras ----------
create table if not exists caixas (
  id uuid primary key default gen_random_uuid(),
  aberto_em timestamptz not null default now(),
  fechado_em timestamptz,
  valor_abertura numeric(12,2) not null default 0,
  valor_fechamento_informado numeric(12,2),
  status text not null default 'aberto', -- aberto | fechado
  observacao text,
  created_at timestamptz not null default now()
);
create index if not exists caixas_status_idx on caixas (status);

create table if not exists movimentacoes_caixa (
  id uuid primary key default gen_random_uuid(),
  caixa_id uuid not null references caixas(id) on delete cascade,
  tipo text not null,              -- venda | sangria | suprimento
  valor numeric(12,2) not null,
  forma_pagamento text,            -- só para tipo = venda
  descricao text,
  created_at timestamptz not null default now()
);
create index if not exists movimentacoes_caixa_caixa_idx on movimentacoes_caixa (caixa_id);

alter table caixas enable row level security;
alter table movimentacoes_caixa enable row level security;
create policy "caixas autenticada" on caixas for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');
create policy "movimentacoes_caixa autenticada" on movimentacoes_caixa for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');

-- ---------- equipe: funcionários e pagamento de diária ----------
create table if not exists funcionarios (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  funcao text,
  ativo boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists diarias (
  id uuid primary key default gen_random_uuid(),
  funcionario_nome text not null,
  valor numeric(12,2) not null,
  data date not null,
  created_at timestamptz not null default now()
);
create index if not exists diarias_data_idx on diarias (data);

alter table funcionarios enable row level security;
alter table diarias enable row level security;
create policy "funcionarios autenticada" on funcionarios for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');
create policy "diarias autenticada" on diarias for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');

-- ---------- taxa de entrega por bairro ----------
create table if not exists bairros_entrega (
  id uuid primary key default gen_random_uuid(),
  nome text not null unique,
  taxa numeric(12,2) not null,
  ativo boolean not null default true,
  created_at timestamptz not null default now()
);
alter table bairros_entrega enable row level security;
create policy "bairros_entrega leitura publica" on bairros_entrega for select using (true);
create policy "bairros_entrega escrita autenticada" on bairros_entrega for insert with check (auth.role() = 'authenticated');
create policy "bairros_entrega update autenticada" on bairros_entrega for update using (auth.role() = 'authenticated');
create policy "bairros_entrega delete autenticada" on bairros_entrega for delete using (auth.role() = 'authenticated');

-- ---------- pedido agendado para um dia de funcionamento futuro ----------
alter table pedidos add column if not exists data_pedido date;

-- ---------- cupom visível no site / aceite automático de pedidos ----------
alter table configuracoes add column if not exists cupom_ativo boolean not null default true;
alter table configuracoes add column if not exists aceitar_pedidos_automatico boolean not null default false;

-- ---------- loja aberta/fechada e tempo de entrega (igual a supabase/migracao-loja-e-entrega.sql) ----------
alter table configuracoes add column if not exists loja_fechada boolean not null default false;
alter table configuracoes add column if not exists mensagem_loja_fechada text;
alter table configuracoes add column if not exists tempo_entrega_min integer not null default 40;
alter table configuracoes add column if not exists tempo_entrega_max integer not null default 60;
alter table configuracoes add column if not exists mostrar_tempo_entrega boolean not null default false;

-- proteção no banco: com a loja fechada no painel, nenhum pedido novo entra,
-- mesmo que o cliente esteja com o site aberto há horas sem recarregar
create or replace function bloquear_pedido_loja_fechada()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from configuracoes where id = 1 and loja_fechada) then
    raise exception 'Loja fechada: pedidos pausados no momento.';
  end if;
  return new;
end; $$;

drop trigger if exists pedidos_bloqueia_loja_fechada on pedidos;
create trigger pedidos_bloqueia_loja_fechada
  before insert on pedidos
  for each row execute function bloquear_pedido_loja_fechada();

-- ---------- status do pedido para o cliente (igual a supabase/migracao-seguranca-pedidos.sql) ----------
create or replace function status_pedido(p_id uuid)
returns table (id uuid, status text, tipo_entrega text, total numeric, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.status, p.tipo_entrega, p.total, p.created_at from pedidos p where p.id = p_id;
$$;
grant execute on function status_pedido(uuid) to anon, authenticated;

-- ---------- depois deste arquivo ----------
-- Rode também, nesta ordem: migracao-loja-e-entrega.sql, migracao-contatos.sql e migracao-seguranca.sql
-- (a última fecha o acesso: painel só para administradores, pedidos e cupons fora do alcance público).


-- ########## migracao-loja-e-entrega.sql ##########
-- =====================================================================
-- Loja aberta/fechada + tempo estimado de entrega (controlados pelo /admin)
--
-- Rode UMA vez no Supabase: SQL Editor -> New query -> cole tudo -> Run.
-- Pode rodar de novo sem problema (tudo usa "if not exists" / "or replace").
--
-- Sem estas colunas, o botão "Salvar configurações" do painel dá erro
-- (inclusive para horários e taxa), e o botão LOJA ABERTA / FECHADA não funciona.
-- =====================================================================

-- campos novos na tabela de configurações
alter table configuracoes add column if not exists loja_fechada boolean not null default false;
alter table configuracoes add column if not exists mensagem_loja_fechada text;
alter table configuracoes add column if not exists tempo_entrega_min integer not null default 40;
alter table configuracoes add column if not exists tempo_entrega_max integer not null default 60;
alter table configuracoes add column if not exists mostrar_tempo_entrega boolean not null default false;

-- proteção no banco: com a loja fechada no painel, nenhum pedido novo entra,
-- mesmo que o cliente esteja com o site aberto há horas sem recarregar
create or replace function bloquear_pedido_loja_fechada()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from configuracoes where id = 1 and loja_fechada) then
    raise exception 'Loja fechada: pedidos pausados no momento.';
  end if;
  return new;
end; $$;

drop trigger if exists pedidos_bloqueia_loja_fechada on pedidos;
create trigger pedidos_bloqueia_loja_fechada
  before insert on pedidos
  for each row execute function bloquear_pedido_loja_fechada();


-- ########## migracao-contatos.sql ##########
-- =====================================================================
-- Contatos de clientes (aba "Contatos" do /admin, com exportação para Excel)
--
-- Rode UMA vez no Supabase: SQL Editor -> New query -> cole tudo -> Run.
-- Pode rodar de novo sem problema.
--
-- O site grava nome + WhatsApp assim que a pessoa preenche os dois campos no
-- checkout (mesmo que ela desista antes de enviar o pedido), e atualiza quando
-- o pedido é enviado. Um telefone = um contato (sem duplicados).
-- =====================================================================

create table if not exists contatos (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  telefone text not null unique,                       -- só os dígitos, com DDD (10 ou 11)
  fez_pedido boolean not null default false,           -- false = preencheu os dados e não enviou
  total_pedidos integer not null default 0,
  primeiro_contato timestamptz not null default now(),
  ultimo_contato timestamptz not null default now()
);
create index if not exists contatos_ultimo_idx on contatos (ultimo_contato desc);

-- só quem está logado no painel lê, edita ou apaga; o site público NÃO consegue ler a lista
alter table contatos enable row level security;
drop policy if exists "contatos leitura autenticada" on contatos;
drop policy if exists "contatos update autenticada" on contatos;
drop policy if exists "contatos delete autenticada" on contatos;
create policy "contatos leitura autenticada" on contatos for select using (auth.role() = 'authenticated');
create policy "contatos update autenticada" on contatos for update using (auth.role() = 'authenticated');
create policy "contatos delete autenticada" on contatos for delete using (auth.role() = 'authenticated');

-- o site grava por esta função (ele não tem permissão direta na tabela)
create or replace function registrar_contato(p_nome text, p_telefone text, p_fez_pedido boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_tel text := regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g');
  v_nome text := left(trim(coalesce(p_nome, '')), 120);
begin
  if length(v_tel) not in (10, 11) or length(v_nome) < 2 then
    return;
  end if;
  insert into contatos (nome, telefone, fez_pedido, total_pedidos)
  values (v_nome, v_tel, coalesce(p_fez_pedido, false), case when p_fez_pedido then 1 else 0 end)
  on conflict (telefone) do update set
    nome = excluded.nome,
    fez_pedido = contatos.fez_pedido or excluded.fez_pedido,
    total_pedidos = contatos.total_pedidos + excluded.total_pedidos,
    ultimo_contato = now();
end; $$;
grant execute on function registrar_contato(text, text, boolean) to anon, authenticated;

-- traz para a lista quem já fez pedido antes de existir esta tabela
insert into contatos (nome, telefone, fez_pedido, total_pedidos, primeiro_contato, ultimo_contato)
select distinct on (tel) cliente_nome, tel, true, qtd, primeiro, ultimo
from (
  select
    cliente_nome,
    regexp_replace(cliente_telefone, '\D', '', 'g') as tel,
    created_at,
    count(*) over (partition by regexp_replace(cliente_telefone, '\D', '', 'g')) as qtd,
    min(created_at) over (partition by regexp_replace(cliente_telefone, '\D', '', 'g')) as primeiro,
    max(created_at) over (partition by regexp_replace(cliente_telefone, '\D', '', 'g')) as ultimo
  from pedidos
) p
where length(tel) in (10, 11)
order by tel, created_at desc
on conflict (telefone) do nothing;


-- ########## migracao-balcao-reservas.sql ##########
-- Aba Balcão: pedidos lançados no balcão + reservas (encomendas para retirar).
-- Pode rodar mais de uma vez; não apaga nada.

-- 1) Origem do pedido: 'site' (cliente) ou 'balcao' (lançado no painel).
alter table pedidos add column if not exists origem text not null default 'site';

-- Entregador do pedido (nome de quem levou a entrega).
alter table pedidos add column if not exists entregador text;

-- 2) Reservas / encomendas para retirar.
create table if not exists reservas (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  cliente_nome text not null,
  cliente_telefone text,
  data_retirada date not null,
  hora_retirada text,
  descricao text not null default '',
  total numeric(12,2) not null default 0,
  sinal_pago numeric(12,2) not null default 0,
  observacao text,
  status text not null default 'pendente'
    check (status in ('pendente', 'confirmada', 'retirada', 'cancelada'))
);

create index if not exists reservas_data_idx on reservas (data_retirada);

alter table reservas enable row level security;

-- Só quem está logado no painel mexe nas reservas.
-- Usa eh_admin() se ela existir (migracao-seguranca); senão, usuário autenticado.
do $$
begin
  drop policy if exists "reservas admin" on reservas;
  if exists (select 1 from pg_proc where proname = 'eh_admin') then
    execute 'create policy "reservas admin" on reservas for all using (eh_admin()) with check (eh_admin())';
  else
    execute 'create policy "reservas admin" on reservas for all using (auth.role() = ''authenticated'') with check (auth.role() = ''authenticated'')';
  end if;
end $$;


-- ########## migracao-seguranca.sql ##########
-- =====================================================================
-- SEGURANÇA GERAL do Divino Frango
--
-- Rode por ÚLTIMO, depois de migracao-loja-e-entrega.sql e migracao-contatos.sql,
-- e só com a versão nova do site já publicada.
-- Supabase: SQL Editor -> New query -> cole tudo -> Run. Pode rodar de novo.
--
-- O que este arquivo fecha:
--  1. Painel só para administradores cadastrados (tabela "admins"). Antes, qualquer
--     pessoa que criasse uma conta tinha acesso total a pedidos, caixa, cardápio...
--  2. Pedidos: ninguém de fora lê a tabela (nome, telefone, endereço dos clientes).
--  3. Pedido recalculado pelo banco: preço, taxa, desconto e total vêm do cardápio
--     e das configurações, não do navegador (impede pedido de R$ 1 "editado").
--  4. Estoque e uso de cupom baixados pelo próprio banco, ao gravar o pedido; as
--     funções antigas que qualquer um podia chamar (zerar estoque) foram travadas.
--  5. Cupons: a lista de códigos não fica mais pública; o site só valida um código.
--  6. Todas as tabelas com proteção ligada; regras antigas soltas são apagadas.
--  7. Fotos das notas fiscais: só o painel acessa.
--
-- DEPOIS DE RODAR, faça também no painel do Supabase:
--  * Authentication -> Sign In / Providers -> desligue "Allow new users to sign up".
--  * Authentication -> Users: confira se só aparecem pessoas da loja. Quem estiver
--    lá agora vira administrador (passo 1 abaixo); apague quem não conhecer e rode
--    de novo este arquivo.
-- Para adicionar um administrador novo no futuro (depois de criar o usuário em
-- Authentication -> Users -> Add user):
--    insert into admins (user_id) select id from auth.users where email = 'email@da.pessoa';
-- =====================================================================


-- ---------- 1. administradores ----------
create table if not exists admins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  criado_em timestamptz not null default now()
);
alter table admins enable row level security;  -- sem regras: ninguém lê/edita pela internet

-- todos os usuários que existem hoje no Authentication viram administradores
insert into admins (user_id) select id from auth.users on conflict do nothing;

create or replace function eh_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid());
$$;
grant execute on function eh_admin() to anon, authenticated;


-- ---------- 6. regras de acesso de TODAS as tabelas ----------
-- apaga todas as regras atuais (inclusive antigas tipo "acesso total") e liga a proteção;
-- depois cada tabela ganha "só administrador" + as exceções públicas abaixo
do $$
declare t record; p record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename <> 'admins' loop
    execute format('alter table public.%I enable row level security', t.tablename);
    for p in select policyname from pg_policies where schemaname = 'public' and tablename = t.tablename loop
      execute format('drop policy %I on public.%I', p.policyname, t.tablename);
    end loop;
    execute format('create policy "admin total" on public.%I for all using (eh_admin()) with check (eh_admin())', t.tablename);
  end loop;
end $$;

-- exceções públicas (o site precisa): ver cardápio, configurações e bairros; criar pedido
create policy "leitura publica" on cardapio for select using (true);
create policy "leitura publica" on configuracoes for select using (true);
do $$ begin
  if to_regclass('public.bairros_entrega') is not null then
    execute 'create policy "leitura publica" on bairros_entrega for select using (true)';
  end if;
end $$;
create policy "site cria pedido" on pedidos for insert with check (true);


-- ---------- 2. status do pedido para o cliente (sem dados pessoais) ----------
create or replace function status_pedido(p_id uuid)
returns table (id uuid, status text, tipo_entrega text, total numeric, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.status, p.tipo_entrega, p.total, p.created_at from pedidos p where p.id = p_id;
$$;
grant execute on function status_pedido(uuid) to anon, authenticated;


-- ---------- 5. cupom: o site valida UM código, sem ver a lista ----------
create or replace function validar_cupom(p_codigo text)
returns table (codigo text, tipo text, valor numeric)
language sql stable security definer set search_path = public as $$
  select c.codigo, c.tipo, c.valor from cupons c
  where lower(c.codigo) = lower(trim(p_codigo))
    and c.ativo
    and (c.validade is null or c.validade >= current_date)
    and (c.usos_maximos is null or c.usos_atual < c.usos_maximos)
  limit 1;
$$;
grant execute on function validar_cupom(text) to anon, authenticated;


-- ---------- 3. pedido conferido e recalculado pelo banco ----------
create or replace function validar_pedido()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  it jsonb;
  v_item cardapio%rowtype;
  v_qtd integer;
  v_itens jsonb := '[]'::jsonb;
  v_sub numeric := 0;
  v_taxa numeric := 0;
  v_desc numeric := 0;
  v_cfg configuracoes%rowtype;
  v_cupom record;
  v_bairro_taxa numeric;
  v_tem_bairros boolean := false;
begin
  if new.itens is null or jsonb_typeof(new.itens) <> 'array' or jsonb_array_length(new.itens) = 0 or jsonb_array_length(new.itens) > 50 then
    raise exception 'Pedido sem itens válidos';
  end if;

  for it in select * from jsonb_array_elements(new.itens) loop
    v_qtd := floor((it->>'qtd')::numeric);
    if v_qtd is null or v_qtd < 1 or v_qtd > 99 then
      raise exception 'Quantidade inválida';
    end if;
    v_item := null;
    if (it->>'id') ~* '^[0-9a-f-]{36}$' then
      select * into v_item from cardapio where id = (it->>'id')::uuid;
    end if;
    if v_item.id is null then
      select * into v_item from cardapio where nome = it->>'nome' order by created_at limit 1;
    end if;
    if v_item.id is null or not v_item.disponivel then
      raise exception 'Item indisponível: %', coalesce(it->>'nome', '?');
    end if;
    if v_item.estoque is not null and v_item.estoque < v_qtd then
      raise exception 'Estoque insuficiente: %', v_item.nome;
    end if;
    v_itens := v_itens || jsonb_build_array(jsonb_build_object('id', v_item.id, 'nome', v_item.nome, 'preco', v_item.preco, 'qtd', v_qtd));
    v_sub := v_sub + v_item.preco * v_qtd;
  end loop;

  select * into v_cfg from configuracoes where id = 1;

  if new.tipo_entrega = 'retirada' then
    v_taxa := 0;
  elsif new.tipo_entrega = 'entrega' then
    if to_regclass('public.bairros_entrega') is not null then
      execute 'select exists (select 1 from bairros_entrega where ativo)' into v_tem_bairros;
      execute 'select taxa from bairros_entrega where ativo and lower(trim(nome)) = lower(trim($1)) limit 1'
        into v_bairro_taxa using coalesce(new.bairro, '');
    end if;
    if v_tem_bairros and v_bairro_taxa is null then
      raise exception 'Bairro fora da área de entrega';
    end if;
    v_taxa := coalesce(v_bairro_taxa, v_cfg.taxa_entrega, 0);
  else
    raise exception 'Tipo de entrega inválido';
  end if;

  new.cupom_codigo := nullif(trim(coalesce(new.cupom_codigo, '')), '');
  if new.cupom_codigo is not null and coalesce(v_cfg.cupom_ativo, true) then
    select * into v_cupom from validar_cupom(new.cupom_codigo);
    if v_cupom.codigo is null then
      raise exception 'Cupom inválido';
    end if;
    v_desc := round(least(case when v_cupom.tipo = 'percentual' then v_sub * v_cupom.valor / 100 else v_cupom.valor end, v_sub), 2);
    new.cupom_codigo := v_cupom.codigo;
  else
    new.cupom_codigo := null;
  end if;

  if length(regexp_replace(coalesce(new.cliente_telefone, ''), '\D', '', 'g')) not in (10, 11) then
    raise exception 'Telefone inválido';
  end if;
  if length(trim(coalesce(new.cliente_nome, ''))) < 2 then
    raise exception 'Nome inválido';
  end if;

  new.itens := v_itens;
  new.subtotal := v_sub;
  new.taxa_entrega := v_taxa;
  new.desconto := v_desc;
  new.total := v_sub - v_desc + v_taxa;
  new.status := 'pendente';
  new.created_at := now();
  new.cliente_nome := left(trim(new.cliente_nome), 120);
  new.cliente_telefone := left(trim(new.cliente_telefone), 20);
  new.forma_pagamento := left(coalesce(new.forma_pagamento, ''), 40);
  new.cep := left(new.cep, 9);
  new.endereco := left(new.endereco, 200);
  new.bairro := left(new.bairro, 100);
  new.referencia := left(new.referencia, 200);
  new.observacao := left(new.observacao, 500);
  if new.forma_pagamento <> 'Dinheiro' then
    new.precisa_troco := false;
    new.troco_para := null;
  end if;
  return new;
end; $$;

drop trigger if exists pedidos_valida on pedidos;
create trigger pedidos_valida before insert on pedidos for each row execute function validar_pedido();


-- ---------- 4. estoque e uso de cupom baixados pelo banco ----------
create or replace function baixar_estoque_pedido()
returns trigger language plpgsql security definer set search_path = public as $$
declare it jsonb;
begin
  for it in select * from jsonb_array_elements(new.itens) loop
    update cardapio set estoque = greatest(estoque - (it->>'qtd')::integer, 0)
    where id = (it->>'id')::uuid and estoque is not null;
  end loop;
  if new.cupom_codigo is not null then
    update cupons set usos_atual = usos_atual + 1 where lower(codigo) = lower(new.cupom_codigo);
  end if;
  return null;
end; $$;

drop trigger if exists pedidos_baixa_estoque on pedidos;
create trigger pedidos_baixa_estoque after insert on pedidos for each row execute function baixar_estoque_pedido();

-- funções antigas que o site chamava direto: ninguém de fora pode mais usar
-- (sem isso, qualquer um zerava o estoque de qualquer produto)
do $$ begin
  if to_regprocedure('public.decrementar_estoque(uuid, integer)') is not null then
    revoke execute on function public.decrementar_estoque(uuid, integer) from public, anon, authenticated;
  end if;
  if to_regprocedure('public.usar_cupom(text)') is not null then
    revoke execute on function public.usar_cupom(text) from public, anon, authenticated;
  end if;
end $$;


-- ---------- 7. arquivos (fotos do cardápio e notas fiscais) ----------
update storage.buckets set public = false where id = 'notas-fiscais';

do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname = 'storage' and tablename = 'objects' loop
    execute format('drop policy %I on storage.objects', p.policyname);
  end loop;
end $$;

create policy "cardapio fotos leitura publica" on storage.objects for select using (bucket_id = 'cardapio');
create policy "cardapio fotos admin" on storage.objects for all
  using (bucket_id = 'cardapio' and eh_admin()) with check (bucket_id = 'cardapio' and eh_admin());
create policy "notas fiscais admin" on storage.objects for all
  using (bucket_id = 'notas-fiscais' and eh_admin()) with check (bucket_id = 'notas-fiscais' and eh_admin());


-- ########## migracao-financeiro.sql ##########
-- =====================================================================
-- FINANCEIRO do Divino Frango
--
-- Rode DEPOIS de migracao-seguranca.sql (usa a função eh_admin() criada lá).
-- Supabase: SQL Editor -> New query -> cole tudo -> Run. Pode rodar de novo.
--
-- O que este arquivo faz (nada existente é apagado ou alterado, só acrescentado):
--  1. Cria a tabela "despesas" (outras despesas lançadas à mão: aluguel, energia...).
--  2. Cria a coluna opcional movimentacoes_caixa.data_referencia, para lançar o
--     "total do dia" de um dia anterior no dia certo. Vazia = vale o dia do lançamento.
--  3. Cria 3 funções que somam tudo NO BANCO (vendas, diárias, compras e despesas)
--     e devolvem poucas linhas para a aba Financeiro:
--       financeiro_diario, financeiro_despesas_categoria, financeiro_saidas
--     Só administradores conseguem executá-las.
--
-- Regras de cálculo (datas no fuso de São Paulo):
--  * Faturamento = fechamento do dia (movimentacoes_caixa, tipo 'venda').
--                  Os pedidos do site NÃO são somados: o fechamento do dia já inclui
--                  essas vendas (lançadas pelo relatório de cartão e Pix).
--  * Despesas    = diárias + compras (movimentacoes_caixa, tipo 'compra') + despesas.
--  * Suprimento e sangria NÃO entram (são movimento de dinheiro, não venda nem gasto).
--  * Resultado   = faturamento - despesas (resultado de caixa, não lucro contábil).
-- =====================================================================


-- ---------- 1. outras despesas ----------
create table if not exists despesas (
  id uuid primary key default gen_random_uuid(),
  descricao text not null,
  categoria text not null default 'Outros',
  valor numeric(12,2) not null check (valor > 0),
  data date not null default ((now() at time zone 'America/Sao_Paulo')::date),
  forma_pagamento text,
  observacao text,
  created_at timestamptz not null default now()
);
create index if not exists despesas_data_idx on despesas (data);

alter table despesas enable row level security;
drop policy if exists "admin total" on despesas;
create policy "admin total" on despesas for all using (eh_admin()) with check (eh_admin());


-- ---------- 2. data própria para o "total do dia" ----------
alter table movimentacoes_caixa add column if not exists data_referencia date;
create index if not exists movimentacoes_caixa_tipo_created_idx on movimentacoes_caixa (tipo, created_at);


-- ---------- 3. cálculo no banco ----------

-- agrupa o texto livre de forma_pagamento em Pix / Cartão / Dinheiro / Outros
create or replace function fin_forma(p text)
returns text language sql immutable as $$
  select case
    when p is null then 'Outros'
    when lower(p) like '%pix%' then 'Pix'
    when lower(p) like '%dinheiro%' then 'Dinheiro'
    when lower(p) like '%cart%' or lower(p) like '%cr_dito%' or lower(p) like '%d_bito%' then 'Cartão'
    else 'Outros'
  end
$$;

-- uma linha por dia do período (inclusive dias sem movimento)
-- (drop: se uma versão anterior desta função já foi criada, o formato de retorno mudou)
drop function if exists financeiro_diario(date, date);
create or replace function financeiro_diario(p_inicio date, p_fim date)
returns table (
  dia date,
  pix numeric, cartao numeric, dinheiro numeric, outros_pgto numeric,
  faturamento numeric,
  diarias numeric, compras numeric, outras_despesas numeric,
  despesas numeric, resultado numeric
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  with vendas as (
    select coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date) as d,
           fin_forma(m.forma_pagamento) as forma, m.valor as v
    from public.movimentacoes_caixa m
    where m.tipo = 'venda'
  ),
  vf as (
    select x.d,
      coalesce(sum(x.v) filter (where x.forma = 'Pix'), 0)      as v_pix,
      coalesce(sum(x.v) filter (where x.forma = 'Cartão'), 0)   as v_cartao,
      coalesce(sum(x.v) filter (where x.forma = 'Dinheiro'), 0) as v_dinheiro,
      coalesce(sum(x.v) filter (where x.forma = 'Outros'), 0)   as v_outros,
      coalesce(sum(x.v), 0)                                     as v_total
    from vendas x
    where x.d between p_inicio and p_fim
    group by x.d
  ),
  dg as (
    select di.data as d, sum(di.valor) as v
    from public.diarias di
    where di.data between p_inicio and p_fim
    group by di.data
  ),
  cg as (
    select c.d, sum(c.v) as v
    from (
      select coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as d, m.valor as v
      from public.movimentacoes_caixa m
      where m.tipo = 'compra'
    ) c
    where c.d between p_inicio and p_fim
    group by c.d
  ),
  og as (
    select de.data as d, sum(de.valor) as v
    from public.despesas de
    where de.data between p_inicio and p_fim
    group by de.data
  )
  select dias.d as dia,
    coalesce(vf.v_pix, 0), coalesce(vf.v_cartao, 0), coalesce(vf.v_dinheiro, 0), coalesce(vf.v_outros, 0),
    coalesce(vf.v_total, 0),
    coalesce(dg.v, 0), coalesce(cg.v, 0), coalesce(og.v, 0),
    coalesce(dg.v, 0) + coalesce(cg.v, 0) + coalesce(og.v, 0),
    coalesce(vf.v_total, 0) - (coalesce(dg.v, 0) + coalesce(cg.v, 0) + coalesce(og.v, 0))
  from (select generate_series(p_inicio::timestamp, p_fim::timestamp, interval '1 day')::date as d) dias
  left join vf on vf.d = dias.d
  left join dg on dg.d = dias.d
  left join cg on cg.d = dias.d
  left join og on og.d = dias.d
  order by dias.d;
end; $$;

-- total por categoria de despesa (compras e diárias automáticas + categorias lançadas à mão)
create or replace function financeiro_despesas_categoria(p_inicio date, p_fim date)
returns table (categoria text, total numeric)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  select t.categoria, sum(t.v) as total
  from (
    select 'Compras'::text as categoria, m.valor as v,
           coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as d
    from public.movimentacoes_caixa m
    where m.tipo = 'compra'
    union all
    select 'Funcionários'::text, di.valor, di.data
    from public.diarias di
    union all
    select coalesce(nullif(trim(de.categoria), ''), 'Outros')::text, de.valor, de.data
    from public.despesas de
  ) t
  where t.d between p_inicio and p_fim
  group by t.categoria
  having sum(t.v) <> 0
  order by sum(t.v) desc;
end; $$;

-- lista das saídas do período (mais recentes primeiro)
create or replace function financeiro_saidas(p_inicio date, p_fim date, p_limite integer default 300)
returns table (
  origem text, id uuid, dia date, categoria text,
  descricao text, valor numeric, forma_pagamento text
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  select s.origem, s.id, s.dia, s.categoria, s.descricao, s.valor, s.forma_pagamento
  from (
    select 'compra'::text as origem, m.id as id,
           coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as dia,
           'Compras'::text as categoria,
           coalesce(nullif(trim(m.descricao), ''), 'Compra')::text as descricao,
           m.valor as valor, 'Caixa'::text as forma_pagamento, m.created_at as ordem
    from public.movimentacoes_caixa m
    where m.tipo = 'compra'
    union all
    select 'diaria'::text, di.id, di.data, 'Funcionários'::text, di.funcionario_nome::text,
           di.valor, null::text, di.created_at
    from public.diarias di
    union all
    select 'despesa'::text, de.id, de.data, de.categoria::text, de.descricao::text,
           de.valor, de.forma_pagamento::text, de.created_at
    from public.despesas de
  ) s
  where s.dia between p_inicio and p_fim
  order by s.dia desc, s.ordem desc
  limit greatest(least(coalesce(p_limite, 300), 1000), 1);
end; $$;

-- só quem está logado chama; dentro de cada função eh_admin() confere o administrador
revoke all on function financeiro_diario(date, date) from public, anon;
revoke all on function financeiro_despesas_categoria(date, date) from public, anon;
revoke all on function financeiro_saidas(date, date, integer) from public, anon;
grant execute on function financeiro_diario(date, date) to authenticated;
grant execute on function financeiro_despesas_categoria(date, date) to authenticated;
grant execute on function financeiro_saidas(date, date, integer) to authenticated;


-- ########## migracao-caixa.sql ##########
-- =====================================================================
-- CAIXA do Divino Frango (nova aba Caixa: vendas do dia, compras e despesas, fechamento mensal)
--
-- Rode DEPOIS de migracao-seguranca.sql e migracao-financeiro.sql (usa eh_admin() e fin_forma()).
-- Supabase: SQL Editor -> New query -> cole tudo -> Run. Pode rodar de novo (é idempotente).
-- Nada existente é apagado: só colunas/tabelas/funções novas e um campo que deixa de ser obrigatório.
--
-- O que este arquivo faz:
--  1. movimentacoes_caixa.caixa_id deixa de ser obrigatório: o caixa novo não depende de "turno"
--     aberto. Os registros antigos continuam com o turno deles.
--  2. Garante (add column if not exists) as colunas que o código já usa e que talvez só existam
--     no seu Supabase: itens, data_compra, observacao, nota_foto_path, data_referencia.
--  3. Cria as colunas de situação do pagamento:
--       movimentacoes_caixa (compras): categoria, situacao, data_pagamento
--       despesas:                       situacao, data_pagamento
--     Tudo que já existe fica "pago" (situacao = 'pago'), como era tratado antes.
--  4. Cria a tabela fechamentos_caixa (saldo inicial e dinheiro contado de cada mês).
--  5. Cria as funções: caixa_dias, caixa_lancamentos e salvar_vendas_dia.
--  6. Atualiza as 3 funções do Financeiro para só contar despesa PAGA (na data do pagamento),
--     para uma compra pendente não aparecer como saída antes de ser paga.
--
-- Fonte oficial de cada informação (não duplica nada):
--  * Vendas ............ movimentacoes_caixa, tipo 'venda' (uma linha por forma de pagamento e dia)
--  * Compras da aba Compras ... movimentacoes_caixa, tipo 'compra'
--  * Outras despesas ... tabela despesas
--  * Diárias da equipe . tabela diarias (continuam na aba Equipe; não entram no Caixa)
-- =====================================================================


-- ---------- 1 e 2. movimentacoes_caixa ----------
alter table movimentacoes_caixa alter column caixa_id drop not null;

alter table movimentacoes_caixa add column if not exists itens jsonb;
alter table movimentacoes_caixa add column if not exists data_compra date;
alter table movimentacoes_caixa add column if not exists observacao text;
alter table movimentacoes_caixa add column if not exists nota_foto_path text;
alter table movimentacoes_caixa add column if not exists data_referencia date;


-- ---------- 3. situação do pagamento ----------
alter table movimentacoes_caixa add column if not exists categoria text;
alter table movimentacoes_caixa add column if not exists situacao text not null default 'pago';
alter table movimentacoes_caixa add column if not exists data_pagamento date;

alter table despesas add column if not exists situacao text not null default 'pago';
alter table despesas add column if not exists data_pagamento date;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'movimentacoes_caixa_situacao_chk') then
    alter table movimentacoes_caixa add constraint movimentacoes_caixa_situacao_chk check (situacao in ('pago', 'pendente'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'despesas_situacao_chk') then
    alter table despesas add constraint despesas_situacao_chk check (situacao in ('pago', 'pendente'));
  end if;
end $$;

create index if not exists despesas_situacao_idx on despesas (situacao) where situacao = 'pendente';
create index if not exists movimentacoes_caixa_pendentes_idx on movimentacoes_caixa (situacao) where situacao = 'pendente';


-- ---------- 4. fechamento mensal ----------
create table if not exists fechamentos_caixa (
  id uuid primary key default gen_random_uuid(),
  mes date not null unique check (extract(day from mes) = 1),   -- sempre o dia 1 do mês
  saldo_inicial numeric(12,2),        -- vazio = usa o dinheiro contado (ou calculado) do mês anterior
  dinheiro_contado numeric(12,2),     -- dinheiro físico contado no fechamento
  observacao text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table fechamentos_caixa enable row level security;
drop policy if exists "admin total" on fechamentos_caixa;
create policy "admin total" on fechamentos_caixa for all using (eh_admin()) with check (eh_admin());


-- ---------- 5. funções da aba Caixa ----------

-- mesma regra da migracao-financeiro.sql (repetida aqui só para este arquivo funcionar sozinho)
create or replace function fin_forma(p text)
returns text language sql immutable as $$
  select case
    when p is null then 'Outros'
    when lower(p) like '%pix%' then 'Pix'
    when lower(p) like '%dinheiro%' then 'Dinheiro'
    when lower(p) like '%cart%' or lower(p) like '%cr_dito%' or lower(p) like '%d_bito%' then 'Cartão'
    else 'Outros'
  end
$$;

-- Uma linha por dia COM movimento. Regras:
--  * venda ......... no dia da venda (data_referencia, ou o dia do lançamento se vazio)
--  * suprimento/sangria no dia do lançamento
--  * compra/despesa PAGA ..... no dia do PAGAMENTO (data_pagamento; se vazio, a data da compra)
--  * compra/despesa PENDENTE . na data da compra (ainda não saiu do caixa)
--  * "dinheiro físico": só forma Dinheiro. Compra antiga sem forma de pagamento conta como dinheiro
--    (era assim que o caixa já tratava). Cartão e Pix nunca entram no dinheiro físico.
create or replace function caixa_dias(p_inicio date, p_fim date)
returns table (
  dia date,
  vendas_dinheiro numeric, vendas_cartao numeric, vendas_pix numeric, vendas_outros numeric,
  suprimentos numeric, sangrias numeric,
  pago_total numeric, pago_dinheiro numeric, pendente numeric
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 4000 then raise exception 'Período muito longo'; end if;

  return query
  with ev as (
    select m.tipo::text as kind,
           case
             when m.tipo = 'compra' and m.situacao = 'pago'
               then coalesce(m.data_pagamento, m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date)
             when m.tipo = 'compra'
               then coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date)
             else coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date)
           end as d,
           case
             when m.tipo = 'compra' then fin_forma(coalesce(nullif(trim(m.forma_pagamento), ''), 'Dinheiro'))
             else fin_forma(m.forma_pagamento)
           end as forma,
           m.valor as v,
           case when m.tipo = 'compra' then m.situacao else 'pago' end as sit
    from public.movimentacoes_caixa m
    where m.tipo in ('venda', 'suprimento', 'sangria', 'compra')
    union all
    select 'compra'::text,
           case when de.situacao = 'pago' then coalesce(de.data_pagamento, de.data) else de.data end,
           fin_forma(coalesce(nullif(trim(de.forma_pagamento), ''), 'Outro')),
           de.valor,
           de.situacao
    from public.despesas de
  )
  select e.d as dia,
    coalesce(sum(e.v) filter (where e.kind = 'venda' and e.forma = 'Dinheiro'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'venda' and e.forma = 'Cartão'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'venda' and e.forma = 'Pix'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'venda' and e.forma = 'Outros'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'suprimento'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'sangria'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'compra' and e.sit = 'pago'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'compra' and e.sit = 'pago' and e.forma = 'Dinheiro'), 0),
    coalesce(sum(e.v) filter (where e.kind = 'compra' and e.sit = 'pendente'), 0)
  from ev e
  where e.d between p_inicio and p_fim
  group by e.d
  order by e.d;
end; $$;

-- Lista única de compras (aba Compras) + despesas, para o histórico da aba Caixa.
-- "dia" = dia que conta para o período (pagamento, se pago; data da compra, se pendente).
create or replace function caixa_lancamentos(p_inicio date, p_fim date, p_limite integer default 500)
returns table (
  origem text, id uuid, dia date, data_lancamento date,
  descricao text, categoria text, valor numeric, forma_pagamento text,
  situacao text, data_pagamento date, observacao text
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 4000 then raise exception 'Período muito longo'; end if;

  return query
  select s.origem, s.id, s.dia, s.data_lancamento, s.descricao, s.categoria, s.valor,
         s.forma_pagamento, s.situacao, s.data_pagamento, s.observacao
  from (
    select 'compra'::text as origem, m.id as id,
           case
             when m.situacao = 'pago'
               then coalesce(m.data_pagamento, m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date)
             else coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date)
           end as dia,
           coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as data_lancamento,
           coalesce(nullif(trim(m.descricao), ''), 'Compra')::text as descricao,
           coalesce(nullif(trim(m.categoria), ''), 'Compras')::text as categoria,
           m.valor as valor,
           coalesce(nullif(trim(m.forma_pagamento), ''), 'Dinheiro')::text as forma_pagamento,
           m.situacao::text as situacao,
           m.data_pagamento as data_pagamento,
           m.observacao::text as observacao,
           m.created_at as ordem
    from public.movimentacoes_caixa m
    where m.tipo = 'compra'
    union all
    select 'despesa'::text, de.id,
           case when de.situacao = 'pago' then coalesce(de.data_pagamento, de.data) else de.data end,
           de.data,
           de.descricao::text,
           coalesce(nullif(trim(de.categoria), ''), 'Outras despesas')::text,
           de.valor,
           coalesce(nullif(trim(de.forma_pagamento), ''), 'Outro')::text,
           de.situacao::text,
           de.data_pagamento,
           de.observacao::text,
           de.created_at
    from public.despesas de
  ) s
  where s.dia between p_inicio and p_fim
  order by s.dia desc, s.ordem desc
  limit greatest(least(coalesce(p_limite, 500), 2000), 1);
end; $$;

-- Grava as vendas de UM dia (dinheiro, cartão e Pix) de uma vez e sem duplicar:
--  * se já existe lançamento da forma naquele dia, ATUALIZA o valor;
--  * se existir mais de uma linha antiga da mesma forma no mesmo dia, deixa só uma;
--  * valor 0 remove a linha daquela forma (correção);
--  * um bloqueio por data impede dois cliques/aparelhos criarem linhas repetidas ao mesmo tempo.
-- Continua gravando em movimentacoes_caixa (tipo 'venda'), então Relatórios e Financeiro enxergam igual.
create or replace function salvar_vendas_dia(
  p_data date, p_dinheiro numeric, p_cartao numeric, p_pix numeric, p_obs text default null
)
returns void
language plpgsql set search_path = public as $$
declare
  f record;
  v_id uuid;
  v_obs text := nullif(trim(coalesce(p_obs, '')), '');
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_data is null then raise exception 'Informe a data das vendas'; end if;
  if p_data > (now() at time zone 'America/Sao_Paulo')::date then raise exception 'A data das vendas não pode ser futura'; end if;
  if coalesce(p_dinheiro, 0) < 0 or coalesce(p_cartao, 0) < 0 or coalesce(p_pix, 0) < 0 then
    raise exception 'Os valores não podem ser negativos';
  end if;

  perform pg_advisory_xact_lock(hashtext('vendas_dia_' || p_data::text));

  for f in
    select * from (values
      ('Dinheiro'::text, round(coalesce(p_dinheiro, 0), 2)),
      ('Cartão'::text,   round(coalesce(p_cartao, 0), 2)),
      ('Pix'::text,      round(coalesce(p_pix, 0), 2))
    ) as t(forma, valor)
  loop
    v_id := null;
    select m.id into v_id
    from movimentacoes_caixa m
    where m.tipo = 'venda'
      and fin_forma(m.forma_pagamento) = fin_forma(f.forma)
      and coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date) = p_data
    order by m.created_at
    limit 1;

    if f.valor > 0 then
      if v_id is null then
        insert into movimentacoes_caixa (caixa_id, tipo, valor, forma_pagamento, descricao, data_referencia, observacao)
        values (null, 'venda', f.valor, f.forma, 'Total do dia', p_data, v_obs);
      else
        update movimentacoes_caixa
           set valor = f.valor, forma_pagamento = f.forma, data_referencia = p_data, observacao = v_obs
         where id = v_id;
        delete from movimentacoes_caixa m
         where m.tipo = 'venda'
           and fin_forma(m.forma_pagamento) = fin_forma(f.forma)
           and coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date) = p_data
           and m.id <> v_id;
      end if;
    else
      delete from movimentacoes_caixa m
       where m.tipo = 'venda'
         and fin_forma(m.forma_pagamento) = fin_forma(f.forma)
         and coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date) = p_data;
    end if;
  end loop;
end; $$;


-- ---------- 6. Financeiro: só despesa PAGA conta, na data do pagamento ----------
-- (mesmas funções de migracao-financeiro.sql, com a regra da situação do pagamento)

create or replace function financeiro_diario(p_inicio date, p_fim date)
returns table (
  dia date,
  pix numeric, cartao numeric, dinheiro numeric, outros_pgto numeric,
  faturamento numeric,
  diarias numeric, compras numeric, outras_despesas numeric,
  despesas numeric, resultado numeric
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  with vendas as (
    select coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date) as d,
           fin_forma(m.forma_pagamento) as forma, m.valor as v
    from public.movimentacoes_caixa m
    where m.tipo = 'venda'
  ),
  vf as (
    select x.d,
      coalesce(sum(x.v) filter (where x.forma = 'Pix'), 0)      as v_pix,
      coalesce(sum(x.v) filter (where x.forma = 'Cartão'), 0)   as v_cartao,
      coalesce(sum(x.v) filter (where x.forma = 'Dinheiro'), 0) as v_dinheiro,
      coalesce(sum(x.v) filter (where x.forma = 'Outros'), 0)   as v_outros,
      coalesce(sum(x.v), 0)                                     as v_total
    from vendas x
    where x.d between p_inicio and p_fim
    group by x.d
  ),
  dg as (
    select di.data as d, sum(di.valor) as v
    from public.diarias di
    where di.data between p_inicio and p_fim
    group by di.data
  ),
  cg as (
    select c.d, sum(c.v) as v
    from (
      select coalesce(m.data_pagamento, m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as d, m.valor as v
      from public.movimentacoes_caixa m
      where m.tipo = 'compra' and m.situacao = 'pago'
    ) c
    where c.d between p_inicio and p_fim
    group by c.d
  ),
  og as (
    select coalesce(de.data_pagamento, de.data) as d, sum(de.valor) as v
    from public.despesas de
    where de.situacao = 'pago' and coalesce(de.data_pagamento, de.data) between p_inicio and p_fim
    group by coalesce(de.data_pagamento, de.data)
  )
  select dias.d as dia,
    coalesce(vf.v_pix, 0), coalesce(vf.v_cartao, 0), coalesce(vf.v_dinheiro, 0), coalesce(vf.v_outros, 0),
    coalesce(vf.v_total, 0),
    coalesce(dg.v, 0), coalesce(cg.v, 0), coalesce(og.v, 0),
    coalesce(dg.v, 0) + coalesce(cg.v, 0) + coalesce(og.v, 0),
    coalesce(vf.v_total, 0) - (coalesce(dg.v, 0) + coalesce(cg.v, 0) + coalesce(og.v, 0))
  from (select generate_series(p_inicio::timestamp, p_fim::timestamp, interval '1 day')::date as d) dias
  left join vf on vf.d = dias.d
  left join dg on dg.d = dias.d
  left join cg on cg.d = dias.d
  left join og on og.d = dias.d
  order by dias.d;
end; $$;

create or replace function financeiro_despesas_categoria(p_inicio date, p_fim date)
returns table (categoria text, total numeric)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  select t.categoria, sum(t.v) as total
  from (
    select coalesce(nullif(trim(m.categoria), ''), 'Compras')::text as categoria, m.valor as v,
           coalesce(m.data_pagamento, m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as d
    from public.movimentacoes_caixa m
    where m.tipo = 'compra' and m.situacao = 'pago'
    union all
    select 'Funcionários'::text, di.valor, di.data
    from public.diarias di
    union all
    select coalesce(nullif(trim(de.categoria), ''), 'Outros')::text, de.valor, coalesce(de.data_pagamento, de.data)
    from public.despesas de
    where de.situacao = 'pago'
  ) t
  where t.d between p_inicio and p_fim
  group by t.categoria
  having sum(t.v) <> 0
  order by sum(t.v) desc;
end; $$;

create or replace function financeiro_saidas(p_inicio date, p_fim date, p_limite integer default 300)
returns table (
  origem text, id uuid, dia date, categoria text,
  descricao text, valor numeric, forma_pagamento text
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  select s.origem, s.id, s.dia, s.categoria, s.descricao, s.valor, s.forma_pagamento
  from (
    select 'compra'::text as origem, m.id as id,
           coalesce(m.data_pagamento, m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as dia,
           coalesce(nullif(trim(m.categoria), ''), 'Compras')::text as categoria,
           coalesce(nullif(trim(m.descricao), ''), 'Compra')::text as descricao,
           m.valor as valor, coalesce(nullif(trim(m.forma_pagamento), ''), 'Caixa')::text as forma_pagamento, m.created_at as ordem
    from public.movimentacoes_caixa m
    where m.tipo = 'compra' and m.situacao = 'pago'
    union all
    select 'diaria'::text, di.id, di.data, 'Funcionários'::text, di.funcionario_nome::text,
           di.valor, null::text, di.created_at
    from public.diarias di
    union all
    select 'despesa'::text, de.id, coalesce(de.data_pagamento, de.data), de.categoria::text, de.descricao::text,
           de.valor, de.forma_pagamento::text, de.created_at
    from public.despesas de
    where de.situacao = 'pago'
  ) s
  where s.dia between p_inicio and p_fim
  order by s.dia desc, s.ordem desc
  limit greatest(least(coalesce(p_limite, 300), 1000), 1);
end; $$;

-- ---------- permissões ----------
revoke all on function caixa_dias(date, date) from public, anon;
revoke all on function caixa_lancamentos(date, date, integer) from public, anon;
revoke all on function salvar_vendas_dia(date, numeric, numeric, numeric, text) from public, anon;
grant execute on function caixa_dias(date, date) to authenticated;
grant execute on function caixa_lancamentos(date, date, integer) to authenticated;
grant execute on function salvar_vendas_dia(date, numeric, numeric, numeric, text) to authenticated;
revoke all on function financeiro_diario(date, date) from public, anon;
revoke all on function financeiro_despesas_categoria(date, date) from public, anon;
revoke all on function financeiro_saidas(date, date, integer) from public, anon;
grant execute on function financeiro_diario(date, date) to authenticated;
grant execute on function financeiro_despesas_categoria(date, date) to authenticated;
grant execute on function financeiro_saidas(date, date, integer) to authenticated;


-- ########## migracao-funcionario.sql ##########
-- Usuário "atendente" (funcionário): só enxerga as abas Pedidos, Balcão, Cardápio e Contatos.
-- O administrador (tabela admins) continua vendo tudo, inclusive os pedidos lançados pelo atendente.
-- Rodar DEPOIS de migracao-seguranca.sql e migracao-balcao-reservas.sql. Pode rodar mais de uma vez.
-- Este arquivo já inclui o que faz o migracao-balcao-gatilhos.sql (pode rodar os dois, a ordem não importa).

-- 1) Quem é atendente. Sem policies: ninguém lê nem grava direto; o acesso é só pelas funções abaixo.
create table if not exists public.atendentes (
  user_id uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.atendentes enable row level security;

-- 2) Funções de perfil
create or replace function public.eh_atendente()
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (select 1 from public.atendentes where user_id = auth.uid());
$$;

create or replace function public.meu_perfil()
returns text
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v boolean := false;
begin
  if to_regprocedure('public.eh_admin()') is null then
    return 'admin';
  end if;
  execute 'select public.eh_admin()' into v;
  if coalesce(v, false) then
    return 'admin';
  end if;
  if exists (select 1 from public.atendentes where user_id = auth.uid()) then
    return 'atendente';
  end if;
  return 'nenhum';
end; $$;

-- administrador ou atendente: quem pode lançar pedido pelo painel (usada nas travas de pedidos)
create or replace function public.pode_lancar_pedido_painel()
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v boolean := false;
begin
  if to_regprocedure('public.eh_admin()') is null then
    return true;
  end if;
  execute 'select public.eh_admin()' into v;
  if coalesce(v, false) then
    return true;
  end if;
  return exists (select 1 from public.atendentes where user_id = auth.uid());
end; $$;

-- 3) Gerenciar atendentes (só administrador)
create or replace function public.registrar_atendente(p_email text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_id uuid;
  v_adm boolean := false;
begin
  if to_regprocedure('public.eh_admin()') is not null then
    execute 'select public.eh_admin()' into v_adm;
  end if;
  if not coalesce(v_adm, false) then
    raise exception 'Sem permissão';
  end if;
  select id into v_id from auth.users where lower(email) = lower(trim(p_email)) limit 1;
  if v_id is null then
    raise exception 'Usuário não encontrado';
  end if;
  if to_regclass('public.admins') is not null and exists (select 1 from public.admins where user_id = v_id) then
    raise exception 'Este usuário já é administrador';
  end if;
  insert into public.atendentes (user_id) values (v_id) on conflict do nothing;
  update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()) where id = v_id;
end; $$;

create or replace function public.listar_atendentes()
returns table (user_id uuid, email text, criado_em timestamptz)
language plpgsql
security definer
set search_path to 'public'
as $$
#variable_conflict use_column
declare
  v_adm boolean := false;
begin
  if to_regprocedure('public.eh_admin()') is not null then
    execute 'select public.eh_admin()' into v_adm;
  end if;
  if not coalesce(v_adm, false) then
    raise exception 'Sem permissão';
  end if;
  return query
    select a.user_id, u.email::text, a.created_at
    from public.atendentes a
    join auth.users u on u.id = a.user_id
    order by a.created_at;
end; $$;

create or replace function public.remover_atendente(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_adm boolean := false;
begin
  if to_regprocedure('public.eh_admin()') is not null then
    execute 'select public.eh_admin()' into v_adm;
  end if;
  if not coalesce(v_adm, false) then
    raise exception 'Sem permissão';
  end if;
  delete from public.atendentes where user_id = p_user_id;
end; $$;

revoke all on function public.registrar_atendente(text) from public, anon;
revoke all on function public.listar_atendentes() from public, anon;
revoke all on function public.remover_atendente(uuid) from public, anon;
revoke all on function public.meu_perfil() from public, anon;
revoke all on function public.eh_atendente() from public, anon;
grant execute on function public.registrar_atendente(text) to authenticated;
grant execute on function public.listar_atendentes() to authenticated;
grant execute on function public.remover_atendente(uuid) to authenticated;
grant execute on function public.meu_perfil() to authenticated;
grant execute on function public.eh_atendente() to authenticated;

-- 4) O que o atendente pode ler e gravar (só estas tabelas; sem caixa, compras, equipe, financeiro)
do $do$
begin
  if to_regclass('public.pedidos') is not null then
    execute 'drop policy if exists "atendente pedidos ver" on public.pedidos';
    execute 'create policy "atendente pedidos ver" on public.pedidos for select to authenticated using (public.eh_atendente())';
    execute 'drop policy if exists "atendente pedidos criar" on public.pedidos';
    execute 'create policy "atendente pedidos criar" on public.pedidos for insert to authenticated with check (public.eh_atendente())';
    execute 'drop policy if exists "atendente pedidos editar" on public.pedidos';
    execute 'create policy "atendente pedidos editar" on public.pedidos for update to authenticated using (public.eh_atendente()) with check (public.eh_atendente())';
  end if;
  if to_regclass('public.cardapio') is not null then
    execute 'drop policy if exists "atendente cardapio" on public.cardapio';
    execute 'create policy "atendente cardapio" on public.cardapio for all to authenticated using (public.eh_atendente()) with check (public.eh_atendente())';
  end if;
  if to_regclass('public.contatos') is not null then
    execute 'drop policy if exists "atendente contatos" on public.contatos';
    execute 'create policy "atendente contatos" on public.contatos for all to authenticated using (public.eh_atendente()) with check (public.eh_atendente())';
  end if;
  -- só leitura: horários/taxa padrão e bairros de entrega (o Balcão usa para calcular a taxa)
  if to_regclass('public.configuracoes') is not null then
    execute 'drop policy if exists "atendente configuracoes ver" on public.configuracoes';
    execute 'create policy "atendente configuracoes ver" on public.configuracoes for select to authenticated using (public.eh_atendente())';
  end if;
  if to_regclass('public.bairros_entrega') is not null then
    execute 'drop policy if exists "atendente bairros ver" on public.bairros_entrega';
    execute 'create policy "atendente bairros ver" on public.bairros_entrega for select to authenticated using (public.eh_atendente())';
  end if;
end
$do$;

-- fotos do cardápio (bucket "cardapio")
do $do$
begin
  execute 'drop policy if exists "atendente cardapio fotos" on storage.objects';
  execute $p$create policy "atendente cardapio fotos" on storage.objects for all to authenticated
    using (bucket_id = 'cardapio' and public.eh_atendente())
    with check (bucket_id = 'cardapio' and public.eh_atendente())$p$;
exception when others then
  raise notice 'Não consegui criar a regra das fotos do cardápio para o atendente (%). O resto foi aplicado.', sqlerrm;
end
$do$;

-- 5) Travas do pedido: pedido do painel (admin ou atendente) passa com telefone opcional, bairro livre e loja fechada
create or replace function public.bloquear_pedido_loja_fechada()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $fn$
begin
  if coalesce(new.origem, 'site') = 'balcao' and coalesce(auth.role(), '') = 'authenticated'
     and public.pode_lancar_pedido_painel() then
    return new;
  end if;
  if exists (select 1 from configuracoes where id = 1 and loja_fechada) then
    raise exception 'Loja fechada: pedidos pausados no momento.';
  end if;
  return new;
end; $fn$;

do $do$
declare
  def text;
  pos int;
  achado text;
  velho text := $v$execute 'select public.eh_admin()' into v_adm_bal;$v$;
  novo text := $n$execute 'select public.pode_lancar_pedido_painel()' into v_adm_bal;$n$;
  injecao text := $inj$
  declare
    v_adm_bal boolean := false;
  begin
    -- bypass_balcao
    if coalesce(new.origem, 'site') = 'balcao' and coalesce(auth.role(), '') = 'authenticated' then
      execute 'select public.pode_lancar_pedido_painel()' into v_adm_bal;
      if v_adm_bal then
        if new.itens is null or jsonb_typeof(new.itens) <> 'array' or jsonb_array_length(new.itens) = 0 then
          raise exception 'Pedido sem itens válidos';
        end if;
        new.cliente_nome := left(trim(coalesce(nullif(trim(new.cliente_nome), ''), 'Balcão')), 120);
        new.cliente_telefone := left(trim(coalesce(new.cliente_telefone, '')), 20);
        new.forma_pagamento := left(coalesce(new.forma_pagamento, ''), 40);
        return new;
      end if;
    end if;
  end;
$inj$;
begin
  def := pg_get_functiondef('public.validar_pedido()'::regprocedure);
  if position('bypass_balcao' in def) > 0 then
    -- já tem o bloco do balcão (versão antiga liberava só admin): troca para admin ou atendente
    if position(velho in def) > 0 then
      execute replace(def, velho, novo);
    end if;
    return;
  end if;
  achado := (regexp_match(def, E'\\n[ \\t]*begin[ \\t]*\\r?\\n'))[1];
  if achado is null then
    raise exception 'Não encontrei o início da função validar_pedido; nada foi alterado. Trecho: [%]',
      replace(replace(substr(def, greatest(position('begin' in lower(def)) - 20, 1), 90), E'\r', '<CR>'), E'\n', '<LF>');
  end if;
  pos := position(achado in def);
  def := substr(def, 1, pos - 1 + length(achado)) || injecao || substr(def, pos + length(achado));
  execute def;
end
$do$;


-- ########## migracao-balcao-gatilhos.sql ##########
-- Pedidos lançados pelo painel (origem 'balcao', usuário logado) passam pelas travas do banco:
--  - telefone opcional, bairro livre, loja fechada não bloqueia;
--  - mantém o status, a taxa e o total enviados pelo painel (a trava normal força status 'pendente').
-- Pedidos do site (visitante sem login) continuam com TODAS as validações de antes.
-- Rodar depois de migracao-balcao-reservas.sql (precisa da coluna pedidos.origem). Pode rodar mais de uma vez.

-- 1) validar_pedido: insere um bloco no começo da função existente, sem reescrever o resto.
do $do$
declare
  def text;
  pos int;
  achado text;
  injecao text := $inj$
  declare
    v_adm_bal boolean := false;
  begin
    -- bypass_balcao
    if coalesce(new.origem, 'site') = 'balcao' and coalesce(auth.role(), '') = 'authenticated' then
      if to_regprocedure('public.eh_admin()') is not null then
        execute 'select public.eh_admin()' into v_adm_bal;
      else
        v_adm_bal := true;
      end if;
      if v_adm_bal then
        if new.itens is null or jsonb_typeof(new.itens) <> 'array' or jsonb_array_length(new.itens) = 0 then
          raise exception 'Pedido sem itens válidos';
        end if;
        new.cliente_nome := left(trim(coalesce(nullif(trim(new.cliente_nome), ''), 'Balcão')), 120);
        new.cliente_telefone := left(trim(coalesce(new.cliente_telefone, '')), 20);
        new.forma_pagamento := left(coalesce(new.forma_pagamento, ''), 40);
        return new;
      end if;
    end if;
  end;
$inj$;
begin
  def := pg_get_functiondef('public.validar_pedido()'::regprocedure);
  if position('bypass_balcao' in def) > 0 then
    return; -- já aplicado
  end if;
  -- acha a linha "begin" que abre o corpo da função (aceita fim de linha \n ou \r\n)
  achado := (regexp_match(def, E'\\n[ \\t]*begin[ \\t]*\\r?\\n'))[1];
  if achado is null then
    raise exception 'Não encontrei o início da função validar_pedido; nada foi alterado. Trecho: [%]',
      replace(replace(substr(def, greatest(position('begin' in lower(def)) - 20, 1), 90), E'\r', '<CR>'), E'\n', '<LF>');
  end if;
  pos := position(achado in def);
  def := substr(def, 1, pos - 1 + length(achado)) || injecao || substr(def, pos + length(achado));
  execute def;
end
$do$;

-- 2) bloquear_pedido_loja_fechada: pedido do painel passa mesmo com a loja fechada.
create or replace function public.bloquear_pedido_loja_fechada()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_adm boolean := false;
begin
  if coalesce(new.origem, 'site') = 'balcao' and coalesce(auth.role(), '') = 'authenticated' then
    if to_regprocedure('public.eh_admin()') is not null then
      execute 'select public.eh_admin()' into v_adm;
    else
      v_adm := true;
    end if;
    if v_adm then
      return new;
    end if;
  end if;
  if exists (select 1 from configuracoes where id = 1 and loja_fechada) then
    raise exception 'Loja fechada: pedidos pausados no momento.';
  end if;
  return new;
end; $fn$;


-- ########## migracao-horario.sql ##########
-- Horário que o cliente quer receber o pedido (preenchido só no painel, aba Balcão)
alter table pedidos add column if not exists horario_desejado time;


-- ########## migracao-pago.sql ##########
-- Marca de pedido pago (painel, aba Balcão)
alter table pedidos add column if not exists pago boolean not null default false;


-- ########## migracao-nome-comanda.sql ##########
-- Nome do produto só na comanda impressa (o site continua mostrando o nome normal)
alter table cardapio add column if not exists nome_comanda text;


-- ########## migracao-fila-impressao.sql ##########
-- Fila de impressão: o celular manda a comanda, o computador da loja imprime
create table if not exists fila_impressao (
  id uuid primary key default gen_random_uuid(),
  pedido_id uuid not null,
  created_at timestamptz not null default now(),
  impresso_em timestamptz
);
create index if not exists fila_impressao_pendente_idx on fila_impressao (created_at) where impresso_em is null;

alter table fila_impressao enable row level security;
drop policy if exists "admin total" on fila_impressao;
create policy "admin total" on fila_impressao for all using (eh_admin()) with check (eh_admin());

do $$
begin
  alter publication supabase_realtime add table fila_impressao;
exception when duplicate_object then null;
end $$;


-- ########## migracao-financeiro-pedidos.sql ##########
-- =====================================================================
-- FINANCEIRO e RELATÓRIOS passam a somar os PEDIDOS FINALIZADOS (site e loja) sozinhos.
--
-- Rode no Supabase: SQL Editor -> New query -> cole tudo -> Run. Pode rodar de novo.
--
-- Regra:
--  * Até o dia anterior à data de corte: continua valendo o "total do dia" lançado no Caixa.
--  * A partir da data de corte: o faturamento é a soma de TODOS os pedidos (site e loja),
--    por dia do pedido e forma de pagamento. Cancelados e recusados não entram.
--  * Os lançamentos manuais de venda da data de corte em diante deixam de contar (evita somar duas vezes).
--  * O valor é o total do pedido (inclui a taxa de entrega).
-- Para mudar a data de corte, troque a data abaixo e rode este arquivo de novo.
-- =====================================================================

create or replace function fin_data_corte()
returns date language sql immutable as $$ select date '2026-11-16' $$;

-- uma linha por dia do período (inclusive dias sem movimento)
-- (drop: se uma versão anterior desta função já foi criada, o formato de retorno mudou)
drop function if exists financeiro_diario(date, date);
create or replace function financeiro_diario(p_inicio date, p_fim date)
returns table (
  dia date,
  pix numeric, cartao numeric, dinheiro numeric, outros_pgto numeric,
  faturamento numeric,
  diarias numeric, compras numeric, outras_despesas numeric,
  despesas numeric, resultado numeric
)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
begin
  if not eh_admin() then raise exception 'Acesso restrito a administradores'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Período inválido'; end if;
  if p_fim - p_inicio > 800 then raise exception 'Período muito longo (máximo 800 dias)'; end if;

  return query
  with vendas as (
    -- antes da data de corte: total do dia lançado à mão no Caixa
    select x.d, x.forma, x.v from (
      select coalesce(m.data_referencia, (m.created_at at time zone 'America/Sao_Paulo')::date) as d,
             fin_forma(m.forma_pagamento) as forma, m.valor as v
      from public.movimentacoes_caixa m
      where m.tipo = 'venda'
    ) x
    where x.d < fin_data_corte()
    union all
    -- a partir da data de corte: todos os pedidos (site e loja), menos cancelados e recusados
    select coalesce(pe.data_pedido, (pe.created_at at time zone 'America/Sao_Paulo')::date) as d,
           fin_forma(pe.forma_pagamento) as forma, pe.total as v
    from public.pedidos pe
    where pe.status not in ('cancelado', 'recusado')
      and coalesce(pe.data_pedido, (pe.created_at at time zone 'America/Sao_Paulo')::date) >= fin_data_corte()
  ),
  vf as (
    select x.d,
      coalesce(sum(x.v) filter (where x.forma = 'Pix'), 0)      as v_pix,
      coalesce(sum(x.v) filter (where x.forma = 'Cartão'), 0)   as v_cartao,
      coalesce(sum(x.v) filter (where x.forma = 'Dinheiro'), 0) as v_dinheiro,
      coalesce(sum(x.v) filter (where x.forma = 'Outros'), 0)   as v_outros,
      coalesce(sum(x.v), 0)                                     as v_total
    from vendas x
    where x.d between p_inicio and p_fim
    group by x.d
  ),
  dg as (
    select di.data as d, sum(di.valor) as v
    from public.diarias di
    where di.data between p_inicio and p_fim
    group by di.data
  ),
  cg as (
    select c.d, sum(c.v) as v
    from (
      select coalesce(m.data_compra::date, (m.created_at at time zone 'America/Sao_Paulo')::date) as d, m.valor as v
      from public.movimentacoes_caixa m
      where m.tipo = 'compra'
    ) c
    where c.d between p_inicio and p_fim
    group by c.d
  ),
  og as (
    select de.data as d, sum(de.valor) as v
    from public.despesas de
    where de.data between p_inicio and p_fim
    group by de.data
  )
  select dias.d as dia,
    coalesce(vf.v_pix, 0), coalesce(vf.v_cartao, 0), coalesce(vf.v_dinheiro, 0), coalesce(vf.v_outros, 0),
    coalesce(vf.v_total, 0),
    coalesce(dg.v, 0), coalesce(cg.v, 0), coalesce(og.v, 0),
    coalesce(dg.v, 0) + coalesce(cg.v, 0) + coalesce(og.v, 0),
    coalesce(vf.v_total, 0) - (coalesce(dg.v, 0) + coalesce(cg.v, 0) + coalesce(og.v, 0))
  from (select generate_series(p_inicio::timestamp, p_fim::timestamp, interval '1 day')::date as d) dias
  left join vf on vf.d = dias.d
  left join dg on dg.d = dias.d
  left join cg on cg.d = dias.d
  left join og on og.d = dias.d
  order by dias.d;
end; $$;


notify pgrst, 'reload schema';


-- ########## migracao-atendente-loja.sql ##########
-- Atendente também pode abrir e fechar a loja (só isso: não altera mais nada da configuração)
create or replace function public.alternar_loja(p_fechada boolean)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.pode_lancar_pedido_painel() then
    raise exception 'Sem permissão';
  end if;
  update public.configuracoes set loja_fechada = p_fechada, updated_at = now() where id = 1;
  return p_fechada;
end; $$;

revoke execute on function public.alternar_loja(boolean) from public, anon;
grant execute on function public.alternar_loja(boolean) to authenticated;

notify pgrst, 'reload schema';

-- ===== migracao-horarios-pedido =====
-- Colunas de horário/cancelamento dos pedidos (existiam no projeto antigo, faltaram na instalação nova)
alter table pedidos add column if not exists pronto_em timestamptz;
alter table pedidos add column if not exists concluido_em timestamptz;
alter table pedidos add column if not exists cancelado_em timestamptz;
alter table pedidos add column if not exists motivo_cancelamento text;
notify pgrst, 'reload schema';
