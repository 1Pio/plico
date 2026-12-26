import { check, lanesFor, plan, destination, slotFingerprint, recoverSlots } from './model.mjs';

const host = 'cc.helwig.plico';
const signatures = (tabs) => tabs.map((t) => [t.id, t.groupId, t.pinned, t.active]);
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const schema = (lanes) => lanes.flatMap((l) => l.tabs.map((t) => [t.id, l.slot]));
const query = (windowId) => chrome.tabs.query({ windowId });
const groupInfo = (windowId) => chrome.tabGroups.query({ windowId });
let channel,
  queue = Promise.resolve(),
  scheduled,
  dirty,
  retry,
  failures = 0;

async function profileID() {
  const { profile } = await chrome.storage.local.get('profile');
  if (typeof profile === 'string' && /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(profile))
    return profile;
  const id = crypto.randomUUID();
  await chrome.storage.local.set({ profile: id });
  return id;
}

async function ensureWindow(c, id) {
  const w = await chrome.windows.get(id);
  check(
    channel === c && w.id === c.window && w.focused && w.type === 'normal' && !w.incognito,
    'Window changed',
  );
}

function enqueue(task) {
  queue = queue.then(task).catch(() => chrome.action.setBadgeText({ text: '!' }));
}

async function read(c) {
  const windows = await chrome.windows.getAll({ windowTypes: ['normal'] });
  const allowed = windows.filter((w) => !w.incognito);
  const w = allowed.find((w) => w.focused) || allowed.find((w) => w.id === c.window) || allowed[0];
  check(w && w.type === 'normal' && Number.isInteger(w.id) && w.id > 0, 'No normal window');
  const key = 'slots:' + w.id;
  const [tabs, groups, saved] = await Promise.all([
    query(w.id),
    groupInfo(w.id),
    chrome.storage.session.get(key),
  ]);
  const active = tabs.find((t) => t.active);
  check(
    active &&
      tabs.length <= 1000 &&
      tabs.every(
        (t, index) =>
          !t.incognito &&
          t.windowId === w.id &&
          t.index === index &&
          Number.isInteger(t.id) &&
          t.id > 0,
      ) &&
      groups.every((g) => g.windowId === w.id),
    'Window changed',
  );
  const isolatedWindow =
    windows.length === 1 && !w.incognito && !chrome.extension?.inIncognitoContext;
  const shape = isolatedWindow ? await slotFingerprint(c.profile, groups, tabs) : null;
  if (c.layout === undefined) c.layout = (await chrome.storage.local.get('layout')).layout ?? null;
  const memory = Object.keys(saved[key] ?? {}).length ? saved[key] : recoverSlots(c.layout, shape);
  const { lanes, slots } = lanesFor(tabs, groups, memory);
  const layout = shape
    ? { signature: shape.signature, slots: shape.ids.map((id) => slots[id]) }
    : null;
  if (!same(c.layout, layout) && (!isolatedWindow || groups.length)) {
    if (layout) await chrome.storage.local.set({ layout });
    else await chrome.storage.local.remove('layout');
    c.layout = layout;
  }
  if (!same(saved[key], slots)) await chrome.storage.session.set({ [key]: slots });
  const fingerprint = [
    w.id,
    w.focused,
    allowed.length,
    signatures(tabs),
    slots,
    tabs.map((t) => t.pendingUrl || t.url),
    groups.map((g) => [g.id, g.title, g.color, g.collapsed]),
  ];
  if (!same(fingerprint, c.fingerprint)) c.revision++;
  c.fingerprint = fingerprint;
  c.window = w.id;
  const state = {
    protocol: 1,
    type: 'snapshot',
    epoch: c.epoch,
    profile: c.profile,
    windowCount: allowed.length,
    revision: c.revision,
    window: String(w.id),
    active: String(active.id),
    lanes,
    focused: w.focused,
    left: w.left,
    top: w.top,
    width: w.width,
    height: w.height,
  };
  check(new TextEncoder().encode(JSON.stringify(state)).length < 950000, 'Window too large');
  return { state, tabs, groups };
}

async function loadIcons(c, state, tabs) {
  for (const tab of tabs.slice(0, 96)) {
    if (channel !== c || c.sent !== state) return;
    if (!tab.favIconUrl || !/^https?:/.test(tab.url) || tab.pendingUrl) continue;
    const key = new URL(tab.url).hostname;
    if (c.icons.get(key) === tab.favIconUrl) continue;
    const path = new URL(chrome.runtime.getURL('/_favicon/'));
    path.searchParams.set('pageUrl', tab.url);
    path.searchParams.set('size', '32');
    try {
      const result = await fetch(path, { signal: AbortSignal.timeout(1500) });
      const bytes = new Uint8Array(await result.arrayBuffer());
      if (!result.ok || bytes.length > 32768 || channel !== c || c.sent !== state) continue;
      c.port.postMessage({
        protocol: 1,
        type: 'icon',
        epoch: c.epoch,
        revision: state.revision,
        window: state.window,
        id: String(tab.id),
        data: btoa(String.fromCharCode(...bytes)),
      });
      if (c.icons.size >= 128) c.icons.delete(c.icons.keys().next().value);
      c.icons.set(key, tab.favIconUrl);
    } catch {}
  }
}

async function publish(c, request, error) {
  if (c !== channel) return;
  c.profile ??= await profileID();
  let state,
    tabs = [];
  try {
    ({ state, tabs } = await read(c));
  } catch {
    state = {
      protocol: 1,
      type: 'snapshot',
      epoch: c.epoch,
      revision: ++c.revision,
      profile: c.profile,
      windowCount: 0,
      window: '',
      active: '',
      focused: false,
      lanes: [],
    };
    error ||= 'Window unavailable';
  }
  if (c !== channel) return;
  if (!request && same(state, c.sent)) {
    void loadIcons(c, c.sent, tabs);
    return;
  }
  c.sent = state;
  c.port.postMessage({ ...state, request, error });
  void loadIcons(c, state, tabs);
}

function schedule() {
  if (!channel) return;
  dirty = true;
  if (scheduled) return;
  scheduled = setTimeout(
    () =>
      enqueue(async () => {
        dirty = false;
        try {
          if (channel) await publish(channel);
        } finally {
          scheduled = null;
          if (dirty) schedule();
        }
      }),
    16,
  );
}

async function organize(c, m, { tabs, state, groups }) {
  const missing = plan(m, state);
  const windowId = Number(state.window);
  const expected = tabs.map((t) => ({ ...t }));
  const verify = async () => {
    const [actual] = await Promise.all([query(windowId), ensureWindow(c, windowId)]);
    check(
      c === channel && same(signatures(actual), signatures(expected)),
      'Tabs changed during arrangement',
    );
  };
  const reordered = !same(schema(m.lanes), schema(state.lanes));
  if (reordered || missing.length) {
    const metadata = new Map(groups.map((g) => [String(g.id), g]));
    const unchanged = new Set(
      m.lanes
        .filter(
          (l) =>
            l.slot &&
            same(
              l.tabs.map((t) => t.id),
              state.lanes.find((s) => s.id === l.id)?.tabs.map((t) => t.id),
            ),
        )
        .map((l) => l.id),
    );
    const newIds = new Map();
    for (const { id, url } of missing) {
      await verify();
      const created = await chrome.tabs.create({
        windowId,
        url,
        active: false,
        index: expected.length,
      });
      expected.push({ ...created });
      newIds.set(id, created.id);
    }
    const number = (id) => newIds.get(id) ?? Number(id);
    const reassign = expected.filter((t) => t.groupId !== -1 && !unchanged.has(String(t.groupId)));
    await verify();
    check(same(groups, await groupInfo(windowId)), 'Groups changed during arrangement');
    if (reassign.length) {
      await chrome.tabs.ungroup(reassign.map((t) => t.id));
      for (const t of reassign) t.groupId = -1;
    }
    let index = 0;
    const slots = {};
    for (const lane of m.lanes) {
      const ids = lane.tabs.map((t) => number(t.id));
      if (unchanged.has(lane.id)) {
        slots[lane.id] = lane.slot;
        if (expected[index].id !== ids[0]) {
          await verify();
          await chrome.tabGroups.move(Number(lane.id), { index });
          const from = expected.findIndex((t) => t.id === ids[0]);
          expected.splice(index, 0, ...expected.splice(from, ids.length));
        }
        index += ids.length;
        continue;
      }
      for (const id of ids) {
        if (expected[index].id !== id) {
          await verify();
          await chrome.tabs.move(id, { windowId, index });
          expected.splice(
            index,
            0,
            ...expected.splice(
              expected.findIndex((t) => t.id === id),
              1,
            ),
          );
        }
        index++;
      }
      if (!lane.slot) continue;
      await verify();
      const groupId = await chrome.tabs.group({ tabIds: ids, createProperties: { windowId } });
      for (let i = index - ids.length; i < index; i++) expected[i].groupId = groupId;
      const original = metadata.get(lane.id);
      await verify();
      await chrome.tabGroups.update(groupId, {
        title: original?.title ?? lane.name,
        color: original?.color ?? lane.color,
        collapsed: original?.collapsed ?? false,
      });
      slots[groupId] = lane.slot;
    }
    await verify();
    await chrome.storage.session.set({ ['slots:' + windowId]: slots });
    m.active = String(number(m.active));
  }
  await verify();
  const activated = await chrome.tabs.update(Number(m.active), { active: true });
  check(
    activated?.id === Number(m.active) &&
      activated.windowId === windowId &&
      !activated.incognito &&
      activated.active,
    'Selection changed',
  );
}

async function receive(c, m) {
  if (
    !m ||
    c !== channel ||
    m.protocol !== 1 ||
    m.epoch !== c.epoch ||
    typeof m.request !== 'string' ||
    !/^[\w.-]{1,96}$/.test(m.request) ||
    c.seen.has(m.request)
  )
    return;
  c.seen.add(m.request);
  if (c.seen.size > 512) c.seen.delete(c.seen.values().next().value);
  let error;
  try {
    if (m.type !== 'refresh') {
      const view = await read(c);
      check(
        channel === c &&
          view.state.focused &&
          m.window === view.state.window &&
          Number.isSafeInteger(m.revision) &&
          m.revision === view.state.revision,
        'Stale browser state',
      );
      if (m.type === 'commit' || m.type === 'restore') await organize(c, m, view);
      else {
        const tab = view.tabs.find((t) => String(t.id) === m.active);
        check(tab, 'Target unavailable');
        const [live] = await Promise.all([chrome.tabs.get(tab.id), ensureWindow(c, tab.windowId)]);
        check(
          c === channel &&
            live.windowId === tab.windowId &&
            !live.incognito &&
            live.pinned === tab.pinned &&
            (live.pendingUrl || live.url) === (tab.pendingUrl || tab.url),
          'Tab moved',
        );
        if (m.type === 'close') {
          check(!live.pinned, 'Pinned tab protected');
          chrome.tabs.remove(tab.id).then(
            () => enqueue(() => publish(c, m.request)),
            () => enqueue(() => publish(c, m.request, 'Could not close this tab')),
          );
          return;
        }
        if (m.type === 'mute') await chrome.tabs.update(tab.id, { muted: !live.mutedInfo?.muted });
        else if (m.type === 'search' || m.type === 'edit') {
          const d = destination(m.query);
          const edit = m.type === 'edit';
          if (edit) check(live.active && !live.pinned, 'Active tab changed');
          if (d.url && edit) await chrome.tabs.update(tab.id, { url: d.url });
          else {
            const target = edit
              ? tab
              : await chrome.tabs.create({
                  windowId: tab.windowId,
                  url: d.url || 'about:blank',
                  active: true,
                });
            if (d.query) await chrome.search.query({ text: d.query, tabId: target.id });
          }
        } else throw Error('Unknown request');
      }
    }
  } catch {
    error = 'Helium could not complete the change. Check the current layout.';
  }
  await publish(c, m.request, error);
}

function connect() {
  if (channel) return;
  clearTimeout(retry);
  const port = chrome.runtime.connectNative(host);
  const c = (channel = {
    port,
    epoch: crypto.randomUUID(),
    revision: 0,
    seen: new Set(),
    icons: new Map(),
  });
  port.onMessage.addListener((m) => {
    if (channel !== c) return;
    if (m?.protocol === 1 && m.type === 'ready' && m.epoch === c.epoch) {
      failures = 0;
      chrome.action.setBadgeText({ text: '' });
      chrome.action.setTitle({ title: 'Plico connected' });
      return;
    }
    enqueue(() => receive(c, m));
  });
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    if (c === channel) {
      channel = null;
      chrome.action.setBadgeText({ text: '!' });
      chrome.action.setTitle({
        title: 'Plico disconnected. Check setup and Accessibility, then click to retry.',
      });
      const delay = [300, 1200, 4800][failures++];
      if (delay) retry = setTimeout(connect, delay);
    }
  });
  chrome.action.setBadgeText({ text: '…' });
  enqueue(() => publish(c));
}

for (const event of [
  chrome.tabs.onCreated,
  chrome.tabs.onMoved,
  chrome.tabs.onRemoved,
  chrome.tabs.onActivated,
  chrome.tabs.onAttached,
  chrome.tabs.onDetached,
  chrome.tabs.onReplaced,
  chrome.tabGroups.onCreated,
  chrome.tabGroups.onUpdated,
  chrome.tabGroups.onRemoved,
  chrome.tabGroups.onMoved,
  chrome.windows.onFocusChanged,
  chrome.windows.onBoundsChanged,
  chrome.windows.onCreated,
])
  event.addListener(schedule);
chrome.windows.onRemoved.addListener((id) => {
  chrome.storage.session.remove('slots:' + id);
  schedule();
});
chrome.tabs.onUpdated.addListener((id, change) => {
  if (['url', 'title', 'pinned', 'groupId', 'favIconUrl'].some((k) => k in change)) schedule();
});
chrome.action.onClicked.addListener(() => {
  failures = 0;
  if (channel) {
    channel.sent = null;
    enqueue(() => channel && publish(channel));
  } else connect();
});
chrome.runtime.onInstalled.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
