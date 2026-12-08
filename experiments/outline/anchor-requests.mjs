const MAX_ANCHORS = 512;
const TOKEN = /^[A-Za-z0-9._:-]{1,96}$/;
const isToken = value => typeof value === 'string' && TOKEN.test(value);

export class AnchorRequests {
  #view = null;
  #pending = null;

  activate({ vault, document, revision, anchors }) {
    if (![vault, document, revision].every(isToken)) throw new TypeError('Invalid view identity');
    if (!Array.isArray(anchors) || anchors.length > MAX_ANCHORS) throw new RangeError('Invalid anchor list length');
    const order = Array.from(anchors);
    if (!order.every(isToken)) throw new TypeError('Invalid anchor ID');
    const allowed = new Set(order);
    if (allowed.size !== order.length) throw new TypeError('Duplicate anchor ID');

    const current = this.#view;
    if (current && current.vault === vault && current.document === document && current.revision === revision) {
      if (current.order.length !== order.length || current.order.some((id, i) => id !== order[i])) {
        throw new Error('Anchor list changed without a revision change');
      }
      return current.token;
    }

    const token = Object.freeze({});
    this.#view = { vault, document, revision, order, allowed, token };
    this.#pending = null;
    return token;
  }

  request(token, anchor) {
    const current = this.#view;
    if (!current || current.token !== token || !current.allowed.has(anchor)) return false;
    this.#pending = anchor;
    return true;
  }

  consume(token, laidOut) {
    if (!this.#view || this.#view.token !== token || this.#pending === null ||
        !(laidOut instanceof Set) || !laidOut.has(this.#pending)) return null;
    const target = this.#pending;
    this.#pending = null;
    return target;
  }

  close(token) {
    if (!this.#view || this.#view.token !== token) return false;
    this.#view = null;
    this.#pending = null;
    return true;
  }
}
