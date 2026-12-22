'use strict';

// JSON-RPC with the framing of the Language Server Protocol.
class Connection {
	constructor(input, write) {
		this.write = write;
		this.buffer = Buffer.alloc(0);
		this.nextId = 1;
		this.pending = new Map();
		this.requestHandlers = new Map();
		this.notificationHandlers = new Map();
		input.on('data', chunk => {
			this.buffer = Buffer.concat([this.buffer, chunk]);
			this.readMessages();
		});
	}

	onRequest(method, handler) { this.requestHandlers.set(method, handler); }
	onNotification(method, handler) { this.notificationHandlers.set(method, handler); }

	notify(method, params) { this.send({ method, params }); }

	request(method, params) {
		const id = this.nextId++;
		return new Promise((resolve, reject) => {
			this.pending.set(id, { resolve, reject });
			this.send({ id, method, params });
		});
	}

	send(message) {
		const body = Buffer.from(JSON.stringify({ jsonrpc: '2.0', ...message }));
		this.write(Buffer.concat([Buffer.from(`Content-Length: ${body.length}\r\n\r\n`), body]));
	}

	readMessages() {
		for(;;) {
			const end = this.buffer.indexOf('\r\n\r\n');
			if(end === -1)
				return;
			const length = /^content-length:\s*(\d+)/im.exec(this.buffer.toString('latin1', 0, end));
			if(!length)
				throw new Error('A message has no Content-Length header.');
			const start = end + 4, stop = start + Number(length[1]);
			if(this.buffer.length < stop)
				return;
			const message = JSON.parse(this.buffer.toString('utf8', start, stop));
			this.buffer = this.buffer.subarray(stop);
			this.dispatch(message);
		}
	}

	async dispatch(message) {
		if(message.method === undefined) {
			const pending = this.pending.get(message.id);
			this.pending.delete(message.id);
			if(message.error)
					pending?.reject(new Error(message.error.message));
			else	pending?.resolve(message.result);
			return;
		}

		if(message.id === undefined) {
			try { await this.notificationHandlers.get(message.method)?.(message.params ?? {}); }
			catch(error) { console.error(`${message.method}:`, error); }
			return;
		}

		const handler = this.requestHandlers.get(message.method);
		if(!handler)
			return this.send({ id: message.id, error: { code: -32601, message: `${message.method} is not supported.` } });
		try {
			this.send({ id: message.id, result: (await handler(message.params ?? {})) ?? null });
		}
		catch(error) {
			console.error(`${message.method}:`, error);
			this.send({ id: message.id, error: { code: -32603, message: String(error?.message ?? error) } });
		}
	}
}

module.exports = { Connection };
