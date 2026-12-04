/**
 * purchaseToken.test.ts — one Play purchase token can only unlock one account.
 * Firestore is replaced by a tiny in-memory fake with runTransaction.
 */
import { describe, it, expect, beforeEach, vi } from 'vitest';

const store = new Map<string, Record<string, unknown>>();

vi.mock('../src/firebase.js', () => {
  const doc = (col: string, id: string) => ({ key: `${col}/${id}` });
  const firestore = {
    collection: (col: string) => ({ doc: (id: string) => doc(col, id) }),
    runTransaction: async <T>(fn: (tx: unknown) => Promise<T>) =>
      fn({
        get: async (ref: { key: string }) => ({
          exists: store.has(ref.key),
          data: () => store.get(ref.key),
        }),
        set: (ref: { key: string }, data: Record<string, unknown>) => {
          store.set(ref.key, data);
        },
      }),
  };
  return { getFirebase: () => ({ firestore }), resetFirebase: () => {} };
});

describe('claimPurchaseToken', () => {
  beforeEach(() => store.clear());

  it('first account claims the token', async () => {
    const { claimPurchaseToken } = await import('../src/services/entitlements.js');
    expect(await claimPurchaseToken('alice', 'tok-1', 'premium_lifetime')).toBe('ok');
    expect(store.size).toBe(1);
    const [key, val] = [...store.entries()][0];
    expect(key).toMatch(/^purchase_tokens\/[0-9a-f]{64}$/); // stored hashed
    expect(key).not.toContain('tok-1');
    expect(val).toMatchObject({ uid: 'alice', productId: 'premium_lifetime' });
  });

  it('same account can re-verify (reinstall) without being blocked', async () => {
    const { claimPurchaseToken } = await import('../src/services/entitlements.js');
    await claimPurchaseToken('alice', 'tok-1', 'premium_lifetime');
    expect(await claimPurchaseToken('alice', 'tok-1', 'premium_lifetime')).toBe('ok');
  });

  it('a second account is refused', async () => {
    const { claimPurchaseToken } = await import('../src/services/entitlements.js');
    await claimPurchaseToken('alice', 'tok-1', 'premium_lifetime');
    expect(await claimPurchaseToken('mallory', 'tok-1', 'premium_lifetime')).toBe('taken');
  });

  it('different tokens are independent', async () => {
    const { claimPurchaseToken } = await import('../src/services/entitlements.js');
    await claimPurchaseToken('alice', 'tok-1', 'premium_lifetime');
    expect(await claimPurchaseToken('bob', 'tok-2', 'premium_lifetime')).toBe('ok');
  });
});
