// Example card for a Backstage app (packages/app). Not built here: copy it next to your entity page and adjust
// the imports to your Backstage version. It reads status.json from the status page and shows waiting, last live, risk.
import React from 'react';
import useAsync from 'react-use/lib/useAsync';
import { useEntity } from '@backstage/plugin-catalog-react';
import { InfoCard, Progress, WarningPanel } from '@backstage/core-components';
import { projectOf, summarize, STATUS_URL_ANNOTATION } from './status.mjs';

// Where status.json lives, if the entity does not say (annotation deploycenter.app/status-url).
const DEFAULT_STATUS_URL = 'https://status.example.com/status.json';

export const DeployCenterCard = () => {
  const { entity } = useEntity();
  const name = projectOf(entity);
  const url = (entity.metadata.annotations || {})[STATUS_URL_ANNOTATION] || DEFAULT_STATUS_URL;
  const { value, loading, error } = useAsync(async () => {
    const r = await fetch(url);
    if (!r.ok) throw new Error(`status.json: HTTP ${r.status}`);
    return summarize(await r.json(), name);
  }, [url, name]);

  if (!name) return null;
  if (loading) return <Progress />;
  if (error) return <WarningPanel title="Deploy Center" message={error.message} />;
  if (!value.found) return <WarningPanel title="Deploy Center" message={`No project "${name}" in status.json (${value.reason}).`} />;
  const last = value.lastLiveAt ? new Date(value.lastLiveAt * 1000).toLocaleString() : '–';
  return (
    <InfoCard title="Deploy Center">
      <p>Waiting: {value.waiting}</p>
      <p>Last live: {last}</p>
      <p>Risk: {value.risk}{value.reasons.length ? ` (${value.reasons.join(', ')})` : ''}</p>
    </InfoCard>
  );
};
