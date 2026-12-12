// Client rating, server-side: the caller must be the campaign's
// client, the campaign delivered and unrated. Writes the rating and
// updates the creator's public rating aggregate, so the profile and
// ranking stay live without ever letting a client write the creator
// document directly (the rules forbid it).
// Old campaigns predate clientUid and cannot be rated here; their
// rating stays as the owner set it in the admin app.

function err(status, code, message) {
  return Response.json({error: {code, message}}, {status});
}

export async function submitCampaignRating(env, db, body, uid) {
  const {campaignId, stars} = body || {};
  if (!campaignId || typeof campaignId !== 'string') {
    return err(400, 'invalid-argument', 'campaignId is required.');
  }
  const rating = Number(stars);
  if (!Number.isInteger(rating) || rating < 1 || rating > 5) {
    return err(400, 'invalid-argument', 'Rating must be 1 to 5 stars.');
  }
  const campaign = await db.getDoc('campaigns', campaignId);
  if (!campaign) {
    return err(404, 'not-found', 'Campaign not found.');
  }
  if (campaign.clientUid !== uid) {
    return err(
      403,
      'permission-denied',
      'Only the client who booked this campaign can rate it.',
    );
  }
  if (campaign.status !== 'delivered') {
    return err(
      400,
      'failed-precondition',
      'Only a delivered campaign can be rated.',
    );
  }
  if (campaign.rating != null) {
    return err(
      400,
      'failed-precondition',
      'This campaign is already rated.',
    );
  }
  await db.patchDoc('campaigns', campaignId, {rating});
  const creatorId = campaign.creatorId;
  if (creatorId) {
    const creator = await db.getDoc('creators', creatorId);
    const oldCount = Number(creator?.ratingCount) || 0;
    const oldAvg = Number(creator?.ratingAvg) || 0;
    const newCount = oldCount + 1;
    const newAvg = (oldAvg * oldCount + rating) / newCount;
    await db.patchDoc('creators', creatorId, {
      ratingCount: newCount,
      ratingAvg: newAvg,
    });
  }
  return Response.json({result: {rated: true}});
}
