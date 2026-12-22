'use strict';

// The settings that extensions declare in their manifest, and those from the user.
class Configuration {
	constructor() { this.defaults = {}; this.values = {}; }

	addManifest(manifest) {
		for(const section of [manifest.contributes?.configuration ?? []].flat()) {
			for(const [key, schema] of Object.entries(section.properties ?? {}))
				this.defaults[key] = schema.default ?? defaultForType(schema.type);
		}
	}

	setValues(values) { this.values = flatten(values ?? {}); }

	lookup(key) {
		if(key in this.values)
			return this.values[key];
		if(key in this.defaults)
			return this.defaults[key];

		// A key can stand for all settings that start with it
		const res = {};
		for(const [name, value] of Object.entries({ ...this.defaults, ...this.values })) {
			if(!name.startsWith(`${key}.`))
				continue;
			const parts = name.slice(key.length + 1).split('.');
			const last = parts.pop();
			let target = res;
			for(const part of parts)
				target = isObject(target[part]) ? target[part] : (target[part] = {});
			target[last] = value;
		}
		return Object.keys(res).length ? res : undefined;
	}

	section(name) {
		const fullKey = key => name ? `${name}.${key}` : key;
		return {
			get: (key, fallback) => this.lookup(fullKey(key)) ?? fallback,
			has: key => this.lookup(fullKey(key)) !== undefined,
			inspect: key => ({ key: fullKey(key), defaultValue: this.defaults[fullKey(key)], globalValue: this.values[fullKey(key)] }),
			update: async () => { throw new Error('TextMate does not let extensions change settings.'); },
			...(name && isObject(this.lookup(name)) ? this.lookup(name) : {}),
		};
	}
}

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);

function defaultForType(type) {
	return { boolean: false, string: '', array: [], object: {}, number: 0, integer: 0 }[[type].flat()[0]] ?? null;
}

// { "a": { "b": 1 } } and { "a.b": 1 } are the same. Also keeps the objects themselves.
function flatten(object, prefix = '', res = {}) {
	for(const [key, value] of Object.entries(object)) {
		if(isObject(value))
			flatten(value, `${prefix}${key}.`, res);
		if(!isObject(value) || prefix)
			res[prefix + key] = value;
	}
	return res;
}

module.exports = { Configuration };
