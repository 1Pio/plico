const colors = new Set([
  'grey',
  'blue',
  'red',
  'yellow',
  'green',
  'pink',
  'purple',
  'cyan',
  'orange',
]);
const string = (s, limit) => typeof s === 'string' && s.length <= limit;
const digit = (s) => string(s, 16) && /^[1-9]\d*$/.test(s) && Number.isSafeInteger(Number(s));

export function check(condition, message) {
  if (!condition) throw Error(message);
}

export function asURL(s) {
  check(string(s, 8192), 'Address too long');
  const url = new URL(s);
  check(
    /^https?:$/.test(url.protocol) && !url.username && !url.password,
    'Only regular web pages can be restored',
  );
  return url.href;
}

export function destination(query) {
  check(string(query, 8192) && query.trim(), 'Enter a destination');
  const text = query.trim();
  const youtube = /^!yt\s+(.+)$/i.exec(text);
  if (youtube)
    return {
      url: 'https://www.youtube.com/results?search_query=' + encodeURIComponent(youtube[1]),
    };
  if (/^https?:\/\//i.test(text)) return { url: asURL(text) };
  if (/^(localhost|[\w.-]+:\d+)([/?#]\S*)?$/.test(text)) return { url: asURL('http://' + text) };
  if (/^[\w.-]+\.[a-z]{2,}([/:?#]\S*)?$/i.test(text)) return { url: asURL('https://' + text) };
  return { query: text };
}

export function lanesFor(tabs, groups, remembered) {
  const metadata = new Map(groups.map((group) => [group.id, group]));
  const slots = new Map(),
    used = new Set();
  for (const { id } of groups) {
    const slot = remembered[id];
    if (Number.isInteger(slot) && slot > 0 && slot <= 1000 && !used.has(slot)) {
      slots.set(id, slot);
      used.add(slot);
    }
  }
  const lanes = [];
  const visited = new Set();
  let next = 1,
    loose = 0,
    previous;
  for (const tab of tabs) {
    const group = metadata.get(tab.groupId);
    check(tab.groupId === -1 || group, 'Group changed');
    if (previous !== tab.groupId) {
      if (group) {
        check(!visited.has(group.id), 'Noncontiguous group');
        visited.add(group.id);
      }
      if (group && !slots.has(group.id)) {
        while (used.has(next)) next++;
        slots.set(group.id, next);
        used.add(next);
      }
      const slot = slots.get(tab.groupId) || 0;
      lanes.push(
        group
          ? {
              id: String(group.id),
              name: (group.title || 'Stack ' + slot).slice(0, 256),
              color: group.color,
              slot,
              tabs: [],
            }
          : { id: 'loose:' + loose++, name: '', color: '', slot: 0, tabs: [] },
      );
      previous = tab.groupId;
    }
    lanes.at(-1).tabs.push({
      id: String(tab.id),
      title: (tab.title || 'Untitled').slice(0, 512),
      url: tab.pendingUrl || tab.url || '',
      pinned: tab.pinned,
    });
  }
  return { lanes, slots: Object.fromEntries(slots) };
}

export function plan(m, state) {
  const restoring = m.type === 'restore';
  check(Array.isArray(m.lanes) && m.lanes.length <= 1000, 'Invalid lanes');
  const current = new Map(state.lanes.flatMap((l) => l.tabs.map((t) => [t.id, t])));
  const groups = new Map(state.lanes.filter((l) => l.slot).map((l) => [l.id, l]));
  const ids = new Set(),
    slots = new Set(),
    assigned = new Set(),
    missing = [];
  const pinned = [];
  let unpinned = false;
  for (const l of m.lanes) {
    check(
      l &&
        Array.isArray(l.tabs) &&
        l.tabs.length > 0 &&
        l.tabs.length <= 1000 &&
        Number.isInteger(l.slot) &&
        l.slot >= 0 &&
        l.slot <= 1000,
      'Invalid stack',
    );
    check(string(l.id, 96) && !assigned.has(l.id), 'Repeated lane');
    if (l.slot) {
      const native = groups.get(l.id);
      check(
        !slots.has(l.slot) &&
          string(l.name, 256) &&
          colors.has(l.color) &&
          ((native &&
            native.slot === l.slot &&
            l.name === native.name &&
            l.color === native.color) ||
            (!native && (l.id === 'new:' + l.slot || (restoring && digit(l.id))))),
        'Unknown or repeated stack',
      );
      slots.add(l.slot);
    } else
      check(
        string(l.id, 96) && (l.id === 'loose' || l.id.startsWith('loose:')),
        'Invalid loose lane',
      );
    assigned.add(l.id);
    for (const t of l.tabs) {
      check(
        t && digit(t.id) && !ids.has(t.id) && ids.size < 1000 && typeof t.pinned === 'boolean',
        'Invalid or repeated tab',
      );
      ids.add(t.id);
      const live = current.get(t.id);
      if (!live) {
        check(restoring && !t.pinned && missing.length < 100, 'Unknown or unrestorable tab');
        missing.push({ id: t.id, url: asURL(t.url) });
      } else check(live.pinned === t.pinned, 'Pin state changed');
      if (t.pinned) {
        check(!unpinned && !l.slot, 'Pinned tabs must stay at the front');
        pinned.push(t.id);
      } else unpinned = true;
    }
  }
  check(ids.has(m.active) && [...current.keys()].every((id) => ids.has(id)), 'Tab set changed');
  check(
    [...current.values()]
      .filter((t) => t.pinned)
      .map((t) => t.id)
      .join(',') === pinned.join(','),
    'Pinned order changed',
  );
  return missing;
}

export async function slotFingerprint(profile, groups, tabs) {
  if (!groups.length || groups.length > 1000 || !profile) return null;
  const positions = new Map(groups.map((g) => [g.id, g]));
  const ids = [...new Set(tabs.filter((t) => t.groupId !== -1).map((t) => t.groupId))];
  if (ids.length !== groups.length) return null;
  const named = ids.map((id) => positions.get(id));
  if (named.some((g) => !string(g?.title, 256) || !g.title.trim() || !colors.has(g.color)))
    return null;
  if (new Set(named.map((g) => g.title.trim().normalize().toLowerCase())).size !== ids.length)
    return null;
  const input = JSON.stringify([profile, named.map((g) => [g.title, g.color])]);
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return { ids, signature: btoa(String.fromCharCode(...new Uint8Array(digest))) };
}

export function recoverSlots(saved, current) {
  if (
    !current ||
    saved?.signature !== current.signature ||
    !Array.isArray(saved.slots) ||
    saved.slots.length !== current.ids.length ||
    new Set(saved.slots).size !== current.ids.length ||
    saved.slots.some((n) => !Number.isInteger(n) || n < 1 || n > 1000)
  )
    return {};
  return Object.fromEntries(current.ids.map((id, i) => [id, saved.slots[i]]));
}
