import type { TierInfo } from '@/lib/bridge'

/** Can this size of Minimum 1.0 be picked: it has a model, and it isn't too big for this Mac. */
export const pickable = (t: TierInfo) => t.available && t.fit !== 'refuse'
