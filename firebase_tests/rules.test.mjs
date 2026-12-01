import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteDoc,
  doc,
  getDoc,
  collection,
  getDocs,
  increment,
  query,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

const S = 'businesses/b1/stores/s1';
const S2 = 'businesses/b1/stores/s2';
const OTHER = 'businesses/b2/stores/x1';
let env;

const db = (uid) =>
  uid ? env.authenticatedContext(uid).firestore() : env.unauthenticatedContext().firestore();

const future = () => Timestamp.fromDate(new Date(Date.now() + 86400000));
const past = () => Timestamp.fromDate(new Date(Date.now() - 86400000));

const bill = (byUid, extra = {}) => ({
  number: 'N1',
  items: [],
  subtotalPaise: 1000,
  discountPaise: 100,
  totalPaise: 900,
  cashPaise: 400,
  upiPaise: 500,
  creditPaise: 0,
  customerId: null,
  byUid,
  voided: false,
  ...extra,
});

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-kirana',
    firestore: { rules: readFileSync('../firestore.rules', 'utf8') },
  });
});
after(() => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const d = ctx.firestore();
    const member = (role, storeIds, active = true) => ({ name: role, role, storeIds, active });
    await setDoc(doc(d, 'businesses/b1'), { name: 'Shop', ownerUid: 'owner' });
    await setDoc(doc(d, 'businesses/b2'), { name: 'Rival', ownerUid: 'rival' });
    await setDoc(doc(d, 'businesses/b1/members/owner'), member('owner', []));
    await setDoc(doc(d, 'businesses/b1/members/mgr'), member('manager', ['s1']));
    await setDoc(doc(d, 'businesses/b1/members/cash'), member('cashier', ['s1']));
    await setDoc(doc(d, 'businesses/b1/members/cash2'), member('cashier', ['s2']));
    await setDoc(doc(d, 'businesses/b1/members/gone'), member('cashier', ['s1'], false));
    await setDoc(doc(d, 'businesses/b2/members/rival'), member('owner', []));
    await setDoc(doc(d, S), { name: 'One' });
    await setDoc(doc(d, S2), { name: 'Two' });
    await setDoc(doc(d, OTHER), { name: 'Rival store' });
    await setDoc(doc(d, `${S}/customers/c1`), { name: 'Ravi', balancePaise: 500, creditLimitPaise: 0 });
    await setDoc(doc(d, `${S}/products/p1`), { name: 'Rice', pricePaise: 100, costPaise: 80, stockMilli: 5000 });
    await setDoc(doc(d, `${S}/bills/b1`), bill('cash'));
    await setDoc(doc(d, `${S}/khata/k1`), { customerId: 'c1', amountPaise: 500, byUid: 'cash' });
    await setDoc(doc(d, `${S}/expenses/e1`), { amountPaise: 100, voided: false, byUid: 'cash' });
    await setDoc(doc(d, `${S}/suppliers/su1`), { name: 'W', balancePaise: 0 });
    await setDoc(doc(d, 'invites/GOODCODE'), {
      businessId: 'b1', businessName: 'Shop', role: 'cashier', storeIds: ['s1'],
      createdBy: 'owner', expiresAt: future(), usedBy: null,
    });
    await setDoc(doc(d, 'invites/OLDCODE1'), {
      businessId: 'b1', businessName: 'Shop', role: 'manager', storeIds: ['s1'],
      createdBy: 'owner', expiresAt: past(), usedBy: null,
    });
  });
});

describe('isolation', () => {
  test('anonymous users read nothing', () => assertFails(getDoc(doc(db(null), `${S}/customers/c1`))));
  test('another business is unreadable', () => assertFails(getDoc(doc(db('rival'), `${S}/customers/c1`))));
  test('another business cannot write', () =>
    assertFails(setDoc(doc(db('rival'), `${S}/customers/x`), { name: 'Spy' })));
  test('a member cannot read a store they are not assigned', () =>
    assertFails(getDoc(doc(db('cash2'), `${S}/customers/c1`))));
  test('a member can read their own store', () =>
    assertSucceeds(getDoc(doc(db('cash'), `${S}/customers/c1`))));
  test('the owner reaches every store', () =>
    assertSucceeds(getDoc(doc(db('owner'), `${S2}`))));
  test('a deactivated member is locked out', () =>
    assertFails(getDoc(doc(db('gone'), `${S}/customers/c1`))));
  test('a deactivated member cannot queue a sale', () =>
    assertFails(setDoc(doc(db('gone'), `${S}/bills/x`), bill('gone'))));
  test('a user profile is private', () =>
    assertFails(getDoc(doc(db('cash'), 'users/owner'))));
});

describe('onboarding', () => {
  test('a new owner creates business, member and store together', async () => {
    const d = db('newbie');
    const batch = writeBatch(d);
    batch.set(doc(d, 'businesses/b9'), { name: 'New', ownerUid: 'newbie' });
    batch.set(doc(d, 'businesses/b9/members/newbie'), {
      name: 'N', role: 'owner', storeIds: [], active: true,
    });
    batch.set(doc(d, 'businesses/b9/stores/first'), { name: 'First' });
    batch.set(doc(d, 'users/newbie'), { businessId: 'b9' });
    await assertSucceeds(batch.commit());
  });

  test('a store cannot be added to someone else\'s business', () =>
    assertFails(setDoc(doc(db('newbie'), 'businesses/b1/stores/mine'), { name: 'Mine' })));

  test('nobody can make themselves owner of an existing business', () =>
    assertFails(setDoc(doc(db('newbie'), 'businesses/b1/members/newbie'), {
      name: 'N', role: 'owner', storeIds: [], active: true,
    })));

  const join = (d, uid, code, role = 'cashier', storeIds = ['s1'], bid = 'b1') => {
    const batch = writeBatch(d);
    batch.set(doc(d, `businesses/${bid}/members/${uid}`), {
      name: 'N', role, storeIds, active: true, inviteCode: code,
    });
    batch.update(doc(d, `invites/${code}`), { usedBy: uid, usedAt: serverTimestamp() });
    return batch.commit();
  };

  test('a valid invite joins with the invited role', () =>
    assertSucceeds(join(db('newbie'), 'newbie', 'GOODCODE')));
  test('an invite cannot be upgraded to manager', () =>
    assertFails(join(db('newbie'), 'newbie', 'GOODCODE', 'manager')));
  test('an invite cannot grant other stores', () =>
    assertFails(join(db('newbie'), 'newbie', 'GOODCODE', 'cashier', ['s1', 's2'])));
  test('an invite cannot be used on another business', () =>
    assertFails(join(db('newbie'), 'newbie', 'GOODCODE', 'cashier', ['s1'], 'b2')));
  test('an expired invite is refused', () =>
    assertFails(join(db('newbie'), 'newbie', 'OLDCODE1', 'manager')));
  test('an invite works once only', async () => {
    await assertSucceeds(join(db('newbie'), 'newbie', 'GOODCODE'));
    await assertFails(join(db('second'), 'second', 'GOODCODE'));
  });
  test('joining without burning the invite is refused', () =>
    assertFails(setDoc(doc(db('newbie'), 'businesses/b1/members/newbie'), {
      name: 'N', role: 'cashier', storeIds: ['s1'], active: true, inviteCode: 'GOODCODE',
    })));
  test('joining with a made-up code is refused', () =>
    assertFails(setDoc(doc(db('newbie'), 'businesses/b1/members/newbie'), {
      name: 'N', role: 'cashier', storeIds: ['s1'], active: true, inviteCode: 'NOPE',
    })));
  test('invites cannot be enumerated by outsiders', () =>
    assertFails(getDocs(collection(db('newbie'), 'invites'))));
  test('managers can list their own open invites', () =>
    assertSucceeds(getDocs(query(collection(db('mgr'), 'invites'), where('businessId', '==', 'b1')))));
  test('cashiers cannot create invites', () =>
    assertFails(setDoc(doc(db('cash'), 'invites/NEWCODE1'), {
      businessId: 'b1', role: 'cashier', storeIds: ['s1'], createdBy: 'cash', usedBy: null,
    })));
  test('nobody can invite an owner', () =>
    assertFails(setDoc(doc(db('owner'), 'invites/NEWCODE1'), {
      businessId: 'b1', role: 'owner', storeIds: [], createdBy: 'owner', usedBy: null,
    })));
});

describe('staff control', () => {
  const m = 'businesses/b1/members/cash';
  test('a cashier cannot promote themselves', () =>
    assertFails(updateDoc(doc(db('cash'), m), { role: 'manager' })));
  test('a manager cannot change staff', () =>
    assertFails(updateDoc(doc(db('mgr'), m), { active: false })));
  test('the owner can change staff', () =>
    assertSucceeds(updateDoc(doc(db('owner'), m), { role: 'manager', storeIds: ['s1', 's2'] })));
  test('the owner record cannot be demoted', () =>
    assertFails(updateDoc(doc(db('owner'), 'businesses/b1/members/owner'), { role: 'cashier' })));
  test('business ownership cannot be transferred from the client', () =>
    assertFails(updateDoc(doc(db('owner'), 'businesses/b1'), { ownerUid: 'cash' })));
  test('only the owner adds stores', () =>
    assertFails(setDoc(doc(db('mgr'), 'businesses/b1/stores/s3'), { name: 'Three' })));
  test('cashiers cannot list staff', () =>
    assertFails(getDocs(collection(db('cash'), 'businesses/b1/members'))));
});

describe('sales', () => {
  test('a cashier completes a sale as one batch', async () => {
    const d = db('cash');
    const batch = writeBatch(d);
    batch.set(doc(d, `${S}/bills/new`), bill('cash'));
    batch.set(doc(d, `${S}/products/p1`), { stockMilli: increment(-1000), updatedAt: serverTimestamp() }, { merge: true });
    batch.set(doc(d, `${S}/stockMoves/m1`), { productId: 'p1', deltaMilli: -1000, reason: 'sale', byUid: 'cash' });
    batch.set(doc(d, `${S}/days/2026-11-09`), { dayKey: '2026-11-09', salesPaise: increment(900) }, { merge: true });
    await assertSucceeds(batch.commit());
  });

  test('a credit sale updates the khata in the same batch', async () => {
    const d = db('cash');
    const batch = writeBatch(d);
    batch.set(doc(d, `${S}/bills/new`), bill('cash', { cashPaise: 0, upiPaise: 0, creditPaise: 900, customerId: 'c1' }));
    batch.set(doc(d, `${S}/khata/new`), {
      customerId: 'c1', kind: 'purchase', amountPaise: 900, reversesId: null, byUid: 'cash',
    });
    batch.set(doc(d, `${S}/customers/c1`), { balancePaise: increment(900), updatedAt: serverTimestamp() }, { merge: true });
    await assertSucceeds(batch.commit());
  });

  test('a bill cannot be signed as someone else', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/bills/x`), bill('owner'))));
  test('payments must add up to the total', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/bills/x`), bill('cash', { cashPaise: 1 }))));
  test('the total must equal subtotal less discount', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/bills/x`), bill('cash', { discountPaise: 200 }))));
  test('credit requires a customer', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/bills/x`), bill('cash', { cashPaise: 0, upiPaise: 0, creditPaise: 900 }))));
  test('money must be whole paise', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/bills/x`), bill('cash', { totalPaise: 900.5 }))));
  test('a cashier cannot void a bill', () =>
    assertFails(updateDoc(doc(db('cash'), `${S}/bills/b1`), { voided: true, voidReason: 'x' })));
  test('a manager can void a bill', () =>
    assertSucceeds(updateDoc(doc(db('mgr'), `${S}/bills/b1`), {
      voided: true, voidReason: 'x', voidedBy: 'mgr', voidedAt: serverTimestamp(),
    })));
  test('a void cannot alter the bill amounts', () =>
    assertFails(updateDoc(doc(db('mgr'), `${S}/bills/b1`), { voided: true, totalPaise: 1 })));
  test('bills cannot be deleted, even by the owner', () =>
    assertFails(deleteDoc(doc(db('owner'), `${S}/bills/b1`))));
});

describe('khata ledger', () => {
  const entry = (extra = {}) => ({
    customerId: 'c1', kind: 'payment', amountPaise: -100, reversesId: null, byUid: 'cash', ...extra,
  });
  test('a cashier records a payment', () =>
    assertSucceeds(setDoc(doc(db('cash'), `${S}/khata/x`), entry())));
  test('entries cannot be edited', () =>
    assertFails(updateDoc(doc(db('owner'), `${S}/khata/k1`), { amountPaise: 1 })));
  test('entries cannot be deleted', () =>
    assertFails(deleteDoc(doc(db('owner'), `${S}/khata/k1`))));
  test('a cashier cannot post an adjustment', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/khata/x`), entry({ kind: 'adjustment' }))));
  test('a manager can post an adjustment', () =>
    assertSucceeds(setDoc(doc(db('mgr'), `${S}/khata/x`), entry({ kind: 'adjustment', byUid: 'mgr' }))));
  test('a cashier cannot reverse an entry', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/khata/rev_k1`), entry({ reversesId: 'k1' }))));
  test('a reversal must use the id derived from the original', () =>
    assertFails(setDoc(doc(db('mgr'), `${S}/khata/random`), entry({ reversesId: 'k1', byUid: 'mgr' }))));
  test('the same entry cannot be reversed twice', async () => {
    const data = entry({ reversesId: 'k1', byUid: 'mgr' });
    await assertSucceeds(setDoc(doc(db('mgr'), `${S}/khata/rev_k1`), data));
    await assertFails(setDoc(doc(db('mgr'), `${S}/khata/rev_k1`), data));
  });
  test('a cashier cannot change a credit limit', () =>
    assertFails(updateDoc(doc(db('cash'), `${S}/customers/c1`), { creditLimitPaise: 99999 })));
  test('a cashier cannot archive a customer', () =>
    assertFails(updateDoc(doc(db('cash'), `${S}/customers/c1`), { archived: true })));
  test('a manager can change a credit limit', () =>
    assertSucceeds(updateDoc(doc(db('mgr'), `${S}/customers/c1`), { creditLimitPaise: 99999 })));
  test('customers cannot be deleted', () =>
    assertFails(deleteDoc(doc(db('owner'), `${S}/customers/c1`))));
});

describe('inventory and suppliers', () => {
  test('a cashier cannot change prices', () =>
    assertFails(updateDoc(doc(db('cash'), `${S}/products/p1`), { pricePaise: 1 })));
  test('a cashier cannot hide a price change inside a stock update', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/products/p1`), { stockMilli: increment(-1), pricePaise: 1 }, { merge: true })));
  test('a cashier cannot create products', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/products/x`), { name: 'X' })));
  test('a cashier cannot log a manual stock adjustment', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/stockMoves/x`), {
      productId: 'p1', deltaMilli: 100, reason: 'adjustment', byUid: 'cash',
    })));
  test('a manager can edit a product', () =>
    assertSucceeds(updateDoc(doc(db('mgr'), `${S}/products/p1`), { pricePaise: 150 })));
  test('stock history is immutable', async () => {
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), `${S}/stockMoves/m`), { deltaMilli: 1 }));
    await assertFails(updateDoc(doc(db('owner'), `${S}/stockMoves/m`), { deltaMilli: 2 }));
  });
  test('cashiers cannot see suppliers', () =>
    assertFails(getDoc(doc(db('cash'), `${S}/suppliers/su1`))));
  test('managers can see suppliers', () =>
    assertSucceeds(getDoc(doc(db('mgr'), `${S}/suppliers/su1`))));
  test('cashiers cannot record supplier payments', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/supplierTxns/x`), { amountPaise: 1, byUid: 'cash' })));
});

describe('expenses and rollups', () => {
  test('a cashier can add an expense', () =>
    assertSucceeds(setDoc(doc(db('cash'), `${S}/expenses/x`), { amountPaise: 100, voided: false, byUid: 'cash' })));
  test('an expense must be positive', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/expenses/x`), { amountPaise: -1, voided: false, byUid: 'cash' })));
  test('a cashier cannot void an expense', () =>
    assertFails(updateDoc(doc(db('cash'), `${S}/expenses/e1`), { voided: true })));
  test('a manager can void an expense', () =>
    assertSucceeds(updateDoc(doc(db('mgr'), `${S}/expenses/e1`), {
      voided: true, voidedBy: 'mgr', voidedAt: serverTimestamp(),
    })));
  test('a rollup must be written to its own day', () =>
    assertFails(setDoc(doc(db('cash'), `${S}/days/2026-01-01`), { dayKey: '2026-01-02' })));
  test('rollups cannot be deleted', async () => {
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), `${S}/days/2026-01-01`), { dayKey: '2026-01-01' }));
    await assertFails(deleteDoc(doc(db('owner'), `${S}/days/2026-01-01`)));
  });
});

describe('account deletion', () => {
  const flag = () => ({ deletionRequestedAt: serverTimestamp(), deletionRequestedBy: 'owner' });
  test('the owner can flag their business for erasure', () =>
    assertSucceeds(updateDoc(doc(db('owner'), 'businesses/b1'), flag())));
  test('a manager cannot flag the business', () =>
    assertFails(updateDoc(doc(db('mgr'), 'businesses/b1'), flag())));
  test('another owner cannot flag someone else\'s business', () =>
    assertFails(updateDoc(doc(db('rival'), 'businesses/b1'), flag())));
  test('a user can delete their own profile', async () => {
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'users/cash'), { businessId: 'b1' }));
    await assertSucceeds(deleteDoc(doc(db('cash'), 'users/cash')));
  });
  test('a user cannot delete someone else\'s profile', async () => {
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'users/owner'), { businessId: 'b1' }));
    await assertFails(deleteDoc(doc(db('cash'), 'users/owner')));
  });
});

describe('owner console', () => {
  // The claim comes from tools/admin/set-admin-claim.mjs; the record is the
  // console-made alternative. Either one is enough.
  const boss = () => env.authenticatedContext('boss', { admin: true }).firestore();
  const listed = () => db('listed');
  const usage = (extra = {}) => ({ lastSeen: serverTimestamp(), v: '1.2.0+4', os: 'android', lang: 'te', ...extra });
  const feedback = (uid, extra = {}) => ({
    uid, at: serverTimestamp(), kind: 'idea', text: 'Add a barcode camera', lang: 'en',
    v: '1.2.0+4', os: 'android', done: false, ...extra,
  });
  const notice = (by, extra = {}) => ({
    id: 'n1', active: true, en: 'Update for faster billing', te: '', link: '', at: serverTimestamp(), by, ...extra,
  });

  beforeEach(() => env.withSecurityRulesDisabled(async (ctx) => {
    const d = ctx.firestore();
    await setDoc(doc(d, 'admins/listed'), { since: 'test' });
    await setDoc(doc(d, 'users/owner'), { businessId: 'b1' });
    await setDoc(doc(d, 'users/cash'), { businessId: 'b1' });
    await setDoc(doc(d, 'usage/owner'), { lastSeen: Timestamp.now(), v: '1.2.0+4', os: 'android', lang: 'te' });
    await setDoc(doc(d, 'feedback/f1'), { ...feedback('cash'), at: Timestamp.now() });
    await setDoc(doc(d, 'feedback/f2'), { ...feedback('owner'), at: Timestamp.now() });
    await setDoc(doc(d, 'config/notice'), { ...notice('boss'), at: Timestamp.now() });
  }));

  describe('who is an admin', () => {
    test('nobody can make themselves an admin', () =>
      assertFails(setDoc(doc(db('cash'), 'admins/cash'), { yes: true })));
    test('an admin cannot add another admin', () =>
      assertFails(setDoc(doc(boss(), 'admins/friend'), { yes: true })));
    test('an admin record cannot be removed from the app', () =>
      assertFails(deleteDoc(doc(listed(), 'admins/listed'))));
    test('an account can look up its own admin record', () =>
      assertSucceeds(getDoc(doc(listed(), 'admins/listed'))));
    test('admin records cannot be listed or read by others', async () => {
      await assertFails(getDocs(collection(boss(), 'admins')));
      await assertFails(getDoc(doc(db('cash'), 'admins/listed')));
    });
    test('a claim that is not exactly true grants nothing', () =>
      assertFails(getDocs(collection(
        env.authenticatedContext('fake', { admin: 'yes' }).firestore(), 'usage'))));
  });

  describe('what an admin can read', () => {
    for (const [name, admin] of [['claim', boss], ['record', listed]]) {
      test(`by ${name}: users, usage, feedback and businesses`, async () => {
        await assertSucceeds(getDocs(collection(admin(), 'users')));
        await assertSucceeds(getDocs(collection(admin(), 'usage')));
        await assertSucceeds(getDocs(collection(admin(), 'feedback')));
        await assertSucceeds(getDocs(collection(admin(), 'businesses')));
      });
    }
    test('an owner cannot list users, usage, feedback or other businesses', async () => {
      await assertFails(getDocs(collection(db('owner'), 'users')));
      await assertFails(getDocs(collection(db('owner'), 'usage')));
      await assertFails(getDocs(collection(db('owner'), 'feedback')));
      await assertFails(getDocs(collection(db('owner'), 'businesses')));
    });
    test('an admin reads nothing inside a business', async () => {
      await assertFails(getDoc(doc(boss(), S)));
      await assertFails(getDocs(collection(boss(), 'businesses/b1/stores')));
      await assertFails(getDocs(collection(boss(), 'businesses/b1/members')));
      await assertFails(getDoc(doc(boss(), `${S}/customers/c1`)));
      await assertFails(getDoc(doc(boss(), `${S}/bills/b1`)));
      await assertFails(getDoc(doc(boss(), `${S}/khata/k1`)));
      await assertFails(getDoc(doc(boss(), `${S}/suppliers/su1`)));
      await assertFails(getDocs(collection(boss(), 'invites')));
    });
    test('an admin changes nothing in a business or a user profile', async () => {
      await assertFails(updateDoc(doc(boss(), 'businesses/b1'), { name: 'Mine now' }));
      await assertFails(deleteDoc(doc(boss(), 'businesses/b1')));
      await assertFails(setDoc(doc(boss(), 'users/owner'), { businessId: 'b2' }));
      await assertFails(deleteDoc(doc(boss(), 'usage/owner')));
    });
  });

  describe('usage', () => {
    test('an account reports its own usage', () =>
      assertSucceeds(setDoc(doc(db('cash'), 'usage/cash'), usage())));
    test('an account cannot report for someone else', () =>
      assertFails(setDoc(doc(db('cash'), 'usage/owner'), usage())));
    test('usage carries nothing beyond the four fields', () =>
      assertFails(setDoc(doc(db('cash'), 'usage/cash'), usage({ phone: '9876543210' }))));
    test('the time is the server\'s, not the phone\'s', () =>
      assertFails(setDoc(doc(db('cash'), 'usage/cash'), usage({ lastSeen: past() }))));
    test('platform and language are from a fixed list', async () => {
      await assertFails(setDoc(doc(db('cash'), 'usage/cash'), usage({ os: 'Pixel 9' })));
      await assertFails(setDoc(doc(db('cash'), 'usage/cash'), usage({ lang: 'hi' })));
    });
    test('an account can read and delete its own usage, not another\'s', async () => {
      await assertSucceeds(getDoc(doc(db('owner'), 'usage/owner')));
      await assertFails(getDoc(doc(db('cash'), 'usage/owner')));
      await assertFails(deleteDoc(doc(db('cash'), 'usage/owner')));
      await assertSucceeds(deleteDoc(doc(db('owner'), 'usage/owner')));
    });
  });

  describe('feedback', () => {
    test('a signed-in account sends feedback', () =>
      assertSucceeds(setDoc(doc(db('cash'), 'feedback/x'), feedback('cash'))));
    test('feedback cannot be sent signed out or in another name', async () => {
      await assertFails(setDoc(doc(db(null), 'feedback/x'), feedback('cash')));
      await assertFails(setDoc(doc(db('cash'), 'feedback/x'), feedback('owner')));
    });
    test('feedback is limited in size and shape', async () => {
      await assertFails(setDoc(doc(db('cash'), 'feedback/x'), feedback('cash', { text: '' })));
      await assertFails(setDoc(doc(db('cash'), 'feedback/x'), feedback('cash', { text: 'x'.repeat(2001) })));
      await assertFails(setDoc(doc(db('cash'), 'feedback/x'), feedback('cash', { kind: 'spam' })));
      await assertFails(setDoc(doc(db('cash'), 'feedback/x'), feedback('cash', { done: true })));
      await assertFails(setDoc(doc(db('cash'), 'feedback/x'), feedback('cash', { note: 'fixed, trust me' })));
    });
    test('a sender reads and deletes only their own feedback', async () => {
      await assertSucceeds(getDocs(query(collection(db('cash'), 'feedback'), where('uid', '==', 'cash'))));
      await assertFails(getDoc(doc(db('cash'), 'feedback/f2')));
      await assertFails(deleteDoc(doc(db('cash'), 'feedback/f2')));
      await assertSucceeds(deleteDoc(doc(db('cash'), 'feedback/f1')));
    });
    test('a sender cannot edit feedback after sending', () =>
      assertFails(updateDoc(doc(db('cash'), 'feedback/f1'), { text: 'changed' })));
    test('an admin triages: status, done and a note', () =>
      assertSucceeds(updateDoc(doc(boss(), 'feedback/f1'), { status: 'replied', done: true, note: 'Mailed' })));
    test('an admin cannot rewrite what was said', async () => {
      await assertFails(updateDoc(doc(boss(), 'feedback/f1'), { text: 'I love it' }));
      await assertFails(updateDoc(doc(boss(), 'feedback/f1'), { status: 'ignored' }));
    });
    test('an admin can delete feedback', () =>
      assertSucceeds(deleteDoc(doc(boss(), 'feedback/f1'))));
  });

  describe('notice', () => {
    test('any signed-in account reads the notice', () =>
      assertSucceeds(getDoc(doc(db('cash'), 'config/notice'))));
    test('signed out, the notice is unreadable', () =>
      assertFails(getDoc(doc(db(null), 'config/notice'))));
    test('an admin publishes a notice', async () => {
      await assertSucceeds(setDoc(doc(boss(), 'config/notice'), notice('boss', { link: 'https://play.google.com/store/apps/details?id=dev.chandra.upi_split' })));
      await assertSucceeds(setDoc(doc(listed(), 'config/notice'), notice('listed', { active: false })));
    });
    test('a shop owner cannot publish or take down a notice', async () => {
      await assertFails(setDoc(doc(db('owner'), 'config/notice'), notice('owner')));
      await assertFails(updateDoc(doc(db('owner'), 'config/notice'), { active: false }));
      await assertFails(deleteDoc(doc(db('owner'), 'config/notice')));
    });
    test('a notice is short, signed, and links only to https', async () => {
      await assertFails(setDoc(doc(boss(), 'config/notice'), notice('boss', { en: '' })));
      await assertFails(setDoc(doc(boss(), 'config/notice'), notice('boss', { en: 'x'.repeat(281) })));
      await assertFails(setDoc(doc(boss(), 'config/notice'), notice('someone-else')));
      await assertFails(setDoc(doc(boss(), 'config/notice'), notice('boss', { link: 'http://example.com' })));
      await assertFails(setDoc(doc(boss(), 'config/notice'), notice('boss', { link: 'upi://pay?pa=x@y' })));
      await assertFails(setDoc(doc(boss(), 'config/notice'), notice('boss', { minBuild: 99 })));
    });
    test('config holds only the notice', () =>
      assertFails(setDoc(doc(boss(), 'config/other'), notice('boss'))));
  });
});
