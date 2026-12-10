(() => {
  const cfg = window.GOAE_SUPABASE_CONFIG || {};
  const configured = cfg.url && cfg.anonKey && !cfg.url.includes('PEGA_AQUI') && !cfg.anonKey.includes('PEGA_AQUI');
  let client = null;
  if (configured && window.supabase?.createClient) client = window.supabase.createClient(cfg.url, cfg.anonKey);
  window.GOAE = {
    client,
    ready: !!client,
    escape(value='') { return String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); },
    async rpc(name, args={}) {
      if (!client) throw new Error('La conexión con Supabase todavía no está configurada.');
      const { data, error } = await client.rpc(name, args);
      if (error) throw error;
      return data;
    },
    notify(title, body) {
      if ('Notification' in window && Notification.permission === 'granted') new Notification(title, { body, icon: 'assets/cabecera-goae.webp' });
    }
  };
  document.querySelectorAll('[data-year]').forEach(el => el.textContent = new Date().getFullYear());
})();
