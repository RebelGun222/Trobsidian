/**
 * Standalone UI-side read controller. readNote is injected by the future host
 * adapter; this module neither reads files nor grants access to a vault.
 * selectVault must only be called after the adapter confirms a new binding.
 */
export function createReadState(readNote) {
  if (typeof readNote !== 'function') throw new TypeError('readNote must be a function');
  let vaultId = null;
  let disposed = false;
  const panes = new Map();

  function requireLive() {
    if (disposed) throw new Error('workspace is disposed');
  }

  function requireId(id, name) {
    if (typeof id !== 'string' || id.length === 0) throw new TypeError(name + ' must be a non-empty string');
  }

  function selectVault(nextVaultId) {
    requireLive();
    if (nextVaultId !== null) requireId(nextVaultId, 'vaultId');
    vaultId = nextVaultId;
    // Every explicit binding is a new lifetime, including A -> B -> A.
    panes.clear();
  }

  async function open(paneId, noteId) {
    requireLive();
    requireId(paneId, 'paneId');
    requireId(noteId, 'noteId');
    if (vaultId === null) throw new Error('no vault is bound');
    // Object identity is a private per-open ticket. Neither a repeat path,
    // a repeat vault ID, nor a reused pane ID can recreate it.
    const ticket = Object.freeze({ kind: 'loading', noteId });
    panes.set(paneId, ticket);
    let text, code;
    try {
      const response = await readNote(Object.freeze({ vaultId, noteId }));
      text = response?.text;
      if (typeof text !== 'string') code = 'invalid_result';
    } catch {
      code = 'read_failed';
    }
    if (panes.get(paneId) !== ticket) return 'stale';
    panes.set(paneId, code
      ? Object.freeze({ kind: 'error', noteId, code })
      : Object.freeze({ kind: 'ready', noteId, text }));
    return code ? 'failed' : 'applied';
  }

  return Object.freeze({
    selectVault,
    open,
    view: paneId => panes.get(paneId) ?? null,
    close: paneId => panes.delete(paneId),
    dispose() {
      disposed = true;
      vaultId = null;
      panes.clear();
    },
  });
}
