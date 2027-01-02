import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cookieHeader, validateSession } from './login-core.mjs';
const c = (domain, name, value, extra = {}) => ({ domain, name, value, path: '/', expires: -1, ...extra });
test('exports only applicable official cookies, including signatures', () => {
  assert.equal(cookieHeader([
    c('.jetkvm.com', 'session', 'a=='), c('api.jetkvm.com', 'session.sig', 'b'),
    c('.google.com', 'SID', 'secret'), c('eviljetkvm.com', 'other', 'secret'),
    c('api.jetkvm.com', 'expired', 'x', { expires: 1 }),
    c('api.jetkvm.com', 'scoped', 'x', { path: '/other' })
  ]), 'session=a==; session.sig=b');
});
test('rejects injected values', () => {
  assert.equal(cookieHeader([c('api.jetkvm.com', 'a', 'b\r\nHost: evil'), c('api.jetkvm.com', 'bad name', 'x')]), '');
});
test('requires validated account response; forbids redirects', async () => {
  assert.equal(await validateSession('a=b', async (url, options) => {
    assert.equal(url, 'https://api.jetkvm.com/me');
    assert.equal(options.redirect, 'error');
    return { status: 200, json: async () => ({ sub: 'test-only' }) };
  }), true);
  assert.equal(await validateSession('a=b', async () => ({ status: 401 })), false);
  assert.equal(await validateSession('a=b', async () => ({ status: 200, json: async () => ({}) })), false);
});
