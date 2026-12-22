import { randomBytes, randomInt } from 'node:crypto';
import { dayKey } from './time';

const ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

function randomCode(length: number): string {
  return Array.from(randomBytes(length), (b) => ALPHABET[b % ALPHABET.length]).join('');
}

/** Human-readable reference such as NB261222-7K3MPQ9R2A. */
export const newReference = () => `NB${dayKey().slice(2).replaceAll('-', '')}-${randomCode(10)}`;

const digits = (n: number) => Array.from({ length: n }, () => randomInt(10)).join('');

/** Luhn check digit, so a mistyped account number is rejected before any lookup. */
export function luhnDigit(payload: string): number {
  const sum = [...payload].reverse().reduce((acc, char, i) => {
    let d = Number(char);
    if (i % 2 === 0) d = d * 2 > 9 ? d * 2 - 9 : d * 2;
    return acc + d;
  }, 0);
  return (10 - (sum % 10)) % 10;
}

/** The NOVA prefix makes the number unusable as a real bank account number. */
export function newAccountNumber(): string {
  const payload = digits(9);
  return `NOVA${payload}${luhnDigit(payload)}`;
}

export const isValidAccountNumber = (value: string) =>
  /^NOVA\d{10}$/.test(value) && luhnDigit(value.slice(4, -1)) === Number(value.slice(-1));

/** Not a PAN: contains letters, has no issuer prefix, and cannot pass as a card number. */
export const newDemoCardIdentifier = () => `DEMO-${randomCode(4)}-${randomCode(4)}-${digits(4)}`;

export const newOtpCode = () => randomInt(1_000_000).toString().padStart(6, '0');
