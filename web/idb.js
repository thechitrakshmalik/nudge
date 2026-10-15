/* Tiny IndexedDB key/value store. Loaded by both the page and the service
   worker (the SW cannot see localStorage, and it needs the device creds to
   answer straight from a notification). */
(function (global) {
  const DB_NAME = "pager";
  const STORE = "kv";

  function open() {
    return new Promise((resolve, reject) => {
      const req = indexedDB.open(DB_NAME, 1);
      req.onupgradeneeded = () => {
        if (!req.result.objectStoreNames.contains(STORE)) {
          req.result.createObjectStore(STORE);
        }
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
  }

  function tx(mode, fn) {
    return open().then(
      (db) =>
        new Promise((resolve, reject) => {
          const t = db.transaction(STORE, mode);
          const req = fn(t.objectStore(STORE));
          t.oncomplete = () => resolve(req && req.result);
          t.onerror = () => reject(t.error);
          t.onabort = () => reject(t.error);
        }),
    );
  }

  global.PagerDB = {
    get: (key) => tx("readonly", (store) => store.get(key)),
    set: (key, value) => tx("readwrite", (store) => store.put(value, key)),
    del: (key) => tx("readwrite", (store) => store.delete(key)),
  };
})(self);
