drop policy if exists "services_public_active_read" on public.services;
create policy "services_public_active_read" on public.services for select to anon using (status = 'active');
create policy "services_authenticated_read" on public.services for select to authenticated using (status = 'active' or (select private.is_admin()));
