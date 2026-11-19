// What a recorded session mustn't keep (save-session.mjs takes it out, test/fixtures-privacy.test.mjs checks): cookie
// values, IP addresses, authorization.

export const REDACTED = "<redacted>";
export const SECRET_KEYS = /^(cookie|set-cookie|authorization|proxy-authorization|x-client-ip|x-forwarded-for|x-real-ip|cf-connecting-ip|true-client-ip|forwarded)$/i;
const IPV4 = /(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])/g;
const LOCAL_IPV4 = /^(127\.|0\.0\.0\.0$|10\.|192\.168\.)/;
const COOKIE_PAIR = /\b(GeoIP|[A-Za-z_-]*[Ss]ession[Ii][Dd]|[A-Za-z_-]*[Tt]oken)=(?!<redacted>)[^;\s"'<>]{4,}/g;

/// IPv6 addresses, written out or with `::` (a port after them included), told apart from times (12:30:45) and CSS
/// (a::before): at least four groups of at most four hex digits, at least two of them with a digit in.
function ipv6Tokens(text) {
  const found = [];
  for (const match of text.matchAll(/(?<![0-9a-z:.])[0-9a-f:]{6,}(?![0-9a-z:])/gi)) {
    const token = match[0];
    const groups = token.split(":");
    if (groups.length < 4 || groups.length > 9) continue;
    if (groups.some((group) => group.length > 5)) continue;
    if (groups.length < 8 && !token.includes("::")) continue;
    if (groups.filter((group) => /\d/.test(group)).length < 2) continue;
    found.push(token);
  }
  return found;
}

/// The IP addresses and cookie values in a string.
export function secretsIn(text) {
  const found = (text.match(IPV4) || []).filter((ip) => !LOCAL_IPV4.test(ip));
  found.push(...ipv6Tokens(text));
  for (const match of text.matchAll(COOKIE_PAIR)) found.push(match[0]);
  return found;
}

export function redactString(text) {
  let result = text.replace(IPV4, (ip) => (LOCAL_IPV4.test(ip) ? ip : REDACTED));
  for (const token of ipv6Tokens(result)) result = result.split(token).join(REDACTED);
  return result.replace(COOKIE_PAIR, (_, name) => `${name}=${REDACTED}`);
}
