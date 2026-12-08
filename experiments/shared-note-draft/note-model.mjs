function version(revision, text) {
  if (typeof revision !== 'string' || revision.length === 0 || typeof text !== 'string') {
    throw new TypeError('Expected an opaque non-empty revision and exact text');
  }
  return Object.freeze({ revision, text });
}

export class SharedNote {
  #base;
  #text;
  #generation = 0;
  #conflict = null;
  #reading = null;
  #writing = null;
  #saveGeneration = null;

  constructor({ revision, text }) {
    this.#base = version(revision, text);
    this.#text = text;
  }

  snapshot() {
    return Object.freeze({
      generation: this.#generation,
      baseRevision: this.#base.revision,
      text: this.#text,
      dirty: this.#text !== this.#base.text,
      conflict: this.#conflict,
    });
  }

  edit(generation, text) {
    if (generation !== this.#generation) return false;
    if (typeof text !== 'string') throw new TypeError('Expected exact text');
    if (text !== this.#text) {
      this.#text = text;
      this.#generation++;
    }
    return true;
  }

  beginRead() {
    if (this.#writing) return null;
    this.#reading = Symbol('read');
    return this.#reading;
  }

  acceptRead(ticket, { revision, text }) {
    if (!ticket || ticket !== this.#reading) return 'stale';
    const current = version(revision, text);
    if ((revision === this.#base.revision && text !== this.#base.text) ||
        (revision === this.#conflict?.revision && text !== this.#conflict.text)) {
      throw new Error('Revision reused for different content');
    }
    this.#reading = null;
    return this.#applyRead(current);
  }

  #applyRead(current, preserve = false) {
    if (current.revision === this.#base.revision) {
      if (!this.#conflict) return 'unchanged';
      this.#conflict = null;
      this.#generation++;
      return 'conflict-cleared';
    }
    if (preserve || this.#conflict || this.#text !== this.#base.text) {
      if (current.revision === this.#conflict?.revision) return 'unchanged';
      this.#conflict = current;
      this.#generation++;
      return 'conflict';
    }
    this.#base = current;
    this.#text = current.text;
    this.#conflict = null;
    this.#generation++;
    return 'reloaded';
  }

  keepDraft(generation, reviewedRevision) {
    if (generation !== this.#generation || !this.#conflict ||
        this.#conflict.revision !== reviewedRevision || this.#writing) return false;
    this.#base = this.#conflict;
    this.#conflict = null;
    this.#reading = null;
    this.#generation++;
    return true;
  }

  beginSave() {
    if (this.#writing || this.#conflict || this.#base.text === this.#text) return null;
    this.#reading = null;
    this.#saveGeneration = this.#generation;
    this.#writing = Object.freeze({
      ticket: Symbol('save'),
      expectedRevision: this.#base.revision,
      text: this.#text,
    });
    return this.#writing;
  }

  finishSave(ticket, result) {
    if (!this.#writing || ticket !== this.#writing.ticket) return false;
    const submitted = this.#writing;
    switch (result.status) {
      case 'saved':
        if (result.revision === submitted.expectedRevision) {
          throw new Error('Successful changed save must return a new revision');
        }
        this.#base = version(result.revision, submitted.text);
        break;
      case 'conflict': {
        const current = version(result.current.revision, result.current.text);
        if (current.revision === this.#base.revision) {
          throw new Error('Conflicting disk revision must differ from the expected revision');
        }
        this.#applyRead(current, this.#generation !== this.#saveGeneration);
        break;
      }
      case 'failed':
        break;
      default:
        throw new TypeError('Unknown save result');
    }
    this.#writing = null;
    this.#saveGeneration = null;
    // Invalidate pane transactions that started before the completion.
    this.#generation++;
    return true;
  }
}
