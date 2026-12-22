'use strict';

const path = require('node:path');
const { Disposable } = require('./types');

function matchesFilter(filter, document) {
	if(typeof filter === 'string')
		return filter === '*' || filter === document.languageId;
	if(filter.language && filter.language !== '*' && filter.language !== document.languageId)
		return false;
	if(filter.scheme && filter.scheme !== '*' && filter.scheme !== document.uri.scheme)
		return false;
	if(filter.pattern) {
		const pattern = typeof filter.pattern === 'string' ? filter.pattern : path.join(filter.pattern.baseUri.fsPath, filter.pattern.pattern);
		return path.matchesGlob(document.fileName, pattern);
	}
	return Boolean(filter.language || filter.scheme);
}

const matches = (selector, document) => [selector].flat().some(filter => matchesFilter(filter, document));

// What extensions registered, by kind such as ‘completion’.
class Providers {
	constructor() { this.entries = new Map(); }

	add(kind, selector, provider, options = {}) {
		const entry = { selector, provider, options };
		this.entries.set(kind, [...this.all(kind), entry]);
		return new Disposable(() => this.entries.set(kind, this.all(kind).filter(other => other !== entry)));
	}

	all(kind) { return this.entries.get(kind) ?? []; }
	has(kind) { return this.all(kind).length > 0; }

	// The results of all providers for the document. One that fails does not affect others.
	async collect(kind, document, callback) {
		const results = await Promise.all(this.all(kind).filter(entry => matches(entry.selector, document)).map(async ({ provider }) => {
			try { return await callback(provider); }
			catch(error) {
				if(error !== undefined) // some reject to say that they have nothing
					console.error(`${kind} provider:`, error);
				return undefined;
			}
		}));
		return results.filter(result => result !== undefined && result !== null);
	}
}

module.exports = { Providers, matches };
