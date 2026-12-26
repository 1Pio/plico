import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { destination, lanesFor, plan, slotFingerprint, recoverSlots } from '../helium/model.mjs';

function fixture() {
  const tabs = [-1, 20, 20, -1, 99].map((groupId, index) => ({
    id: index + 1,
    groupId,
    pinned: index === 0,
    url: 'https://example.com/' + index,
    title: 'Tab ' + index,
  }));
  const groups = [
    { id: 99, color: 'green' },
    { id: 20, title: 'Study', color: 'blue' },
  ];
  return lanesFor(tabs, groups, { 20: 4 });
}

test('loose runs, named groups and sparse slots follow native order', () => {
  const view = fixture();
  assert.deepEqual(
    view.lanes.map((l) => [l.slot, l.name, l.tabs.map((t) => t.id)]),
    [
      [0, '', ['1']],
      [4, 'Study', ['2', '3']],
      [0, '', ['4']],
      [1, 'Stack 1', ['5']],
    ],
  );
  assert.deepEqual(view.slots, { 20: 4, 99: 1 });
  assert.deepEqual(plan({ type: 'commit', active: '4', lanes: view.lanes }, view), []);
});

test('cannot omit, duplicate, hijack a slot or relocate a pinned tab', () => {
  for (const mutate of [
    (lanes) => lanes.splice(0, 1),
    (lanes) => lanes.push(lanes[1]),
    (lanes) => (lanes[1].slot = 1),
    (lanes) => lanes.push(lanes.shift()),
    (lanes) => (lanes[0].tabs[0].pinned = false),
    (lanes) => (lanes[2].tabs[0].id = '70'),
  ]) {
    const view = fixture();
    const lanes = structuredClone(view.lanes);
    mutate(lanes);
    assert.throws(() => plan({ type: 'commit', active: '4', lanes }, view));
  }
});

test('restore accepts a missing regular page and rejects unsafe destinations', () => {
  const view = fixture();
  const lanes = structuredClone(view.lanes);
  view.lanes[1].tabs.pop();
  const restore = () => plan({ type: 'restore', active: '3', lanes }, view);
  assert.deepEqual(restore(), [{ id: '3', url: 'https://example.com/2' }]);
  for (const url of [
    'chrome://extensions',
    'file:///tmp/test',
    'javascript:0',
    'https://user@example.com/',
    '',
  ]) {
    lanes[1].tabs[1].url = url;
    assert.throws(restore);
  }
});

test('Helium routes YouTube bangs, ordinary queries and typed URLs separately', () => {
  assert.deepEqual(destination('!yt  lunar & solar'), {
    url: 'https://www.youtube.com/results?search_query=lunar%20%26%20solar',
  });
  assert.deepEqual(destination('!ytube lunar'), { query: '!ytube lunar' });
  assert.deepEqual(destination('example.com'), { url: 'https://example.com/' });
  assert.deepEqual(destination('localhost:8080'), { url: 'http://localhost:8080/' });
  assert.throws(() => destination(' '));
});

test('restore cannot use new group metadata for a surviving numeric id', () => {
  const view = fixture();
  for (const edit of [{ name: 'Changed' }, { color: 'red' }]) {
    const lanes = structuredClone(view.lanes);
    Object.assign(lanes[1], edit);
    assert.throws(() => plan({ type: 'restore', active: '2', lanes }, view));
  }
});

test('ambiguous lane and group identities are rejected', () => {
  const view = fixture();
  const lanes = structuredClone(view.lanes);
  lanes[2].id = lanes[0].id;
  assert.throws(() => plan({ type: 'commit', active: '2', lanes }, view));
  const tabs = [20, -1, 20].map((groupId, id) => ({ id: id + 1, groupId }));
  assert.throws(() => lanesFor(tabs, [{ id: 20 }], {}));
});

test('sparse slots require exact ordered, unambiguous labels, colors and profile', async () => {
  const groups = [
    { id: 20, title: 'Studio', color: 'green' },
    { id: 17, title: 'Reading', color: 'blue' },
  ];
  const tabs = [{ groupId: 17 }, { groupId: -1 }, { groupId: 20 }];
  const shape = await slotFingerprint('profile-A', groups, tabs);
  const record = { signature: shape.signature, slots: [7, 3] };
  const rekeyed = await slotFingerprint(
    'profile-A',
    groups.map((g) => ({ ...g, id: g.id + 50 })),
    [{ groupId: 67 }, { groupId: 70 }],
  );
  assert.deepEqual(recoverSlots(record, rekeyed), { 67: 7, 70: 3 });
  assert.deepEqual(recoverSlots({ ...record, slots: [7, 7] }, rekeyed), {});
  assert.deepEqual(recoverSlots(record, await slotFingerprint('profile-B', groups, tabs)), {});
  assert.deepEqual(
    recoverSlots(record, await slotFingerprint('profile-A', groups, tabs.toReversed())),
    {},
  );
  for (const title of ['', '  ', 'Reading', 'READING', ' reading ']) {
    assert.equal(
      await slotFingerprint('profile-A', [{ ...groups[0], title }, groups[1]], tabs),
      null,
    );
  }
  assert.deepEqual(
    recoverSlots(
      record,
      await slotFingerprint('profile-A', [{ ...groups[0], color: 'blue' }, groups[1]], tabs),
    ),
    {},
  );
  assert.ok(!JSON.stringify(record).includes('Reading'));
});

test('bridge requests only the reviewed local capabilities and excludes private windows', () => {
  const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
  const manifest = JSON.parse(read('../helium/manifest.json'));
  const pkg = JSON.parse(read('../../package.json'));
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.name, 'Plico');
  assert.equal(manifest.version, pkg.version);
  assert.equal(manifest.incognito, 'not_allowed');
  assert.deepEqual(manifest.permissions.toSorted(), [
    'favicon',
    'nativeMessaging',
    'search',
    'storage',
    'tabGroups',
    'tabs',
  ]);
  for (const key of [
    'host_permissions',
    'optional_host_permissions',
    'optional_permissions',
    'content_scripts',
    'externally_connectable',
    'web_accessible_resources',
  ])
    assert.equal(manifest[key], undefined, key);
});
