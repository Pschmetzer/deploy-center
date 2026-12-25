// Reads the status.json of integrations/statuspage and turns one project into what a Backstage card shows:
// waiting, last live, risk. Pure functions, no network, no Backstage import: the card (DeployCenterCard.example.jsx)
// fetches the file and calls summarize().

export const ANNOTATION = 'deploycenter.app/project';
export const STATUS_URL_ANNOTATION = 'deploycenter.app/status-url';

/** The project name an entity asks for, or null. */
export function projectOf(entity) {
  const v = entity && entity.metadata && entity.metadata.annotations && entity.metadata.annotations[ANNOTATION];
  return typeof v === 'string' && v.trim() ? v.trim() : null;
}

/**
 * summarize(status, name, nowSec) -> { found, name, state, waiting, lastLiveAt, risk, reasons }
 * risk is "high", "medium", "low" or "unknown". The reasons are short keys the card can translate.
 * A schema other than 1 or a missing project is reported, never guessed.
 */
export function summarize(status, name, nowSec = Math.floor(Date.now() / 1000)) {
  if (!status || status.schema !== 1 || !Array.isArray(status.projects)) return { found: false, reason: 'schema' };
  const p = status.projects.find((x) => x && x.name === name);
  if (!p) return { found: false, reason: 'project' };
  // next can be empty while something waits (the commits could not be listed): never show 0 then.
  const listed = Array.isArray(p.next) ? p.next.length : 0;
  const waiting = p.waiting ? Math.max(listed, 1) : listed;
  const live = p.state === 'live' || p.state === 'live-failed';
  const lastLiveAt = live && Number.isInteger(p.at) ? p.at : null;
  const reasons = [];
  let risk = 'low';
  if (p.state === 'never' || p.state === 'unknown') risk = 'unknown';
  if (p.state === 'failed') { risk = 'high'; reasons.push('deploy-failed'); }
  if (p.check && p.check.up === false) { risk = 'high'; reasons.push('site-down'); }
  if (risk !== 'high' && p.state === 'live-failed') { risk = 'medium'; reasons.push('last-deploy-failed'); }
  if (risk !== 'high' && p.state === 'building') { risk = 'medium'; reasons.push('building'); }
  if (risk !== 'high' && p.check && p.check.slow) { risk = 'medium'; reasons.push('site-slow'); }
  if (risk !== 'high' && p.maintenance) { risk = 'medium'; reasons.push('maintenance'); }
  if ((risk === 'low' || risk === 'medium') && waiting >= 5) { risk = 'medium'; reasons.push('many-waiting'); }
  if (lastLiveAt && nowSec - lastLiveAt > 30 * 86400 && waiting > 0 && risk === 'low') { risk = 'medium'; reasons.push('stale-with-waiting'); }
  return { found: true, name, state: p.state, waiting, lastLiveAt, risk, reasons };
}
