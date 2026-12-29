// Keep large downloads alive for the lifetime of their tab. Reclaim abandoned
// OPFS directories on the next visit, including after an unexpected tab close.
(() => {
  if (!navigator.storage?.getDirectory || !navigator.locks || !crypto.randomUUID) return;
  const tab = crypto.randomUUID();
  window.l1ftTab = tab;
  navigator.locks.request('l1ft-' + tab, async () => {
    try {
      const root = await navigator.storage.getDirectory();
      for await (const name of root.keys()) {
        const match = /^l1ft-([a-f0-9-]{36})-[a-f0-9-]{36}$/.exec(name);
        if (!match || match[1] === tab) continue;
        await navigator.locks.request('l1ft-' + match[1], { ifAvailable: true }, async lock => {
          if (lock) await root.removeEntry(name, { recursive: true }).catch(() => {});
        });
      }
    } catch { /* Storage can be disabled in private browsing. */ }
    await new Promise(() => {});
  });
})();
