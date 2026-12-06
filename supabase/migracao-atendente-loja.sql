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
