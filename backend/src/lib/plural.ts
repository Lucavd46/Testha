/** Accord en nombre : jamais de « élément(s) », mal prononcé par un lecteur d'écran. En français, zéro est au singulier. */
export const plural = (n: number, one: string, many = `${one}s`) => `${n} ${n < 2 ? one : many}`;
/** Le mot seul, sans le nombre. */
export const accord = (n: number, one: string, many = `${one}s`) => (n < 2 ? one : many);
