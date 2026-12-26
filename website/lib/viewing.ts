/** The app's "Good to Watch" rules and default limits, from ViewingPreferences.swift. */
export type Limits = { cloudCover: number; visibility: number; precipitation: number }
export type Forecast = Limits

export const defaultLimits: Limits = { cloudCover: 25, visibility: 13, precipitation: 5 }

/** What a forecast has too much of for the limits. An empty list means it is good to watch. */
export function misses(forecast: Forecast, limits: Limits): string[] {
  const reasons: string[] = []
  if (forecast.cloudCover > limits.cloudCover) reasons.push("cloudy")
  if (forecast.visibility < limits.visibility) reasons.push("hazy")
  if (forecast.precipitation > limits.precipitation) reasons.push("rainy")
  return reasons
}
