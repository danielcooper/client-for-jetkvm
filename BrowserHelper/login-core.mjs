export const API = 'https://api.jetkvm.com';

// Select only cookies applicable to the official API; never collect Google cookies.
export function cookieHeader(cookies, now = Date.now() / 1000) {
  return cookies.filter(c => {
    const domain = c.domain.replace(/^\./, '');
    return (domain === 'api.jetkvm.com' || domain === 'jetkvm.com') &&
      c.path === '/' && (c.expires === -1 || c.expires > now) &&
      /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/.test(c.name) &&
      !/[\x00-\x20\x7f;]/.test(c.value);
  }).map(c => `${c.name}=${c.value}`).join('; ');
}

export async function validateSession(header, fetcher = fetch) {
  if (!header || Buffer.byteLength(header) > 8192) return false;
  const response = await fetcher(`${API}/me`, {
    headers: { Cookie: header, Accept: 'application/json' },
    redirect: 'error', signal: AbortSignal.timeout(10000)
  });
  if (response.status !== 200) return false;
  const user = await response.json();
  return typeof user.sub === 'string' && user.sub.length > 0;
}
