/**
 * The fields that the agent never fills in: passwords, card numbers, one-time codes. They are in its list, so that it can
 * point at them, and the user fills them in. What is inside `<AgentPrivate>` is not in the list at all.
 */

const BY_SYSTEM = /password|one-?time-?code|sms-?otp|credit-?card|^cc-/i;
/** The names apps give such fields when they say nothing to the system. Whole words: `card` is in `discard` too. */
const BY_NAME = /(^|[^a-z])(password|passwd|passcode|pwd|pin|otp|cvv2?|cvc2?|csc|card ?(number|no|num)|cc ?(number|no|num)|security ?code|ssn|aadhaar|aadhar|iban|account ?(number|no))([^a-z]|$)/i;

/** `cardNumber`, `card_number` and `card-number` as `card number`. */
const words = (name: string): string => name.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_\-.[\]]+/g, ' ');

/** `props`: of a React Native `TextInput`. */
export function isPrivate(props: Record<string, unknown>, label: string): boolean {
  if (props.secureTextEntry === true) return true;
  if ([props.autoComplete, props.textContentType].some((one) => typeof one === 'string' && BY_SYSTEM.test(one))) return true;
  return [props.testID, props.nativeID, props.id, props.placeholder, label].some((name) => typeof name === 'string' && BY_NAME.test(words(name)));
}
