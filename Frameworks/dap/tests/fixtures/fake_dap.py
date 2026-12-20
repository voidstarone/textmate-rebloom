"""A debug adapter that follows a script: fake_dap.py <scenario> <log>.

Writes the requests it gets to the log, one JSON object a line.
"""
import json
import os
import signal
import subprocess
import sys
import time

scenario, log_path = sys.argv[1:3]
log = open(log_path, "a", buffering=1)
sequence = 0


def write(data):
    sys.stdout.buffer.write(data)
    sys.stdout.buffer.flush()


def frame(message):
    body = json.dumps(message).encode()
    return b"Content-Length: %d\r\n\r\n" % len(body) + body


def make(message):
    global sequence
    sequence += 1
    return dict(message, seq=sequence)


def event(name, /, **body):
    write(frame(make({"type": "event", "event": name, "body": body})))


def response(request, success=True, message=None, **body):
    res = {"type": "response", "request_seq": request["seq"], "command": request["command"], "success": success, "body": body}
    if message:
        res["message"] = message
    return frame(make(res))


def respond(request, success=True, message=None, **body):
    write(response(request, success, message, **body))


def read():
    length = None
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            return None
        if line == b"\r\n":
            break
        name, _, value = line.partition(b":")
        if name.lower() == b"content-length":
            length = int(value)
    message = json.loads(sys.stdin.buffer.read(length))
    log.write(json.dumps(message) + "\n")
    return message


def start_program():
    program = subprocess.Popen(["/bin/sleep", "300"], start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    event("process", name="sleep", systemProcessId=program.pid, startMethod="launch")
    log.write(json.dumps({"program": program.pid}) + "\n")
    return program


def breakpoints(request):
    res = []
    for bp in request["arguments"]["breakpoints"]:
        line = bp["line"]
        if line >= 100:
            res.append({"id": line, "verified": False, "message": "No code here."})
        else:
            res.append({"id": line, "verified": True, "line": line + (line % 10 == 3)})  # moves 3, 13, …
    respond(request, breakpoints=res)


if scenario == "exit-at-once":
    sys.stderr.write("cannot start\n")
    sys.exit(3)
if scenario == "garbage":
    write(b"this is not a header\r\n\r\n")
    time.sleep(60)
if scenario == "chatter-first":
    write(b"Welcome to the adapter!\n")
if scenario == "ignore-signals":
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
if scenario == "close-output":
    os.close(1)
    time.sleep(60)

pending_launch = None
source = "/tmp/a.c"
while True:
    request = read()
    if request is None:
        if scenario == "ignore-signals":
            log.write(json.dumps({"pid": os.getpid()}) + "\n")
            time.sleep(60)
        break
    command = request.get("command")

    if request["type"] == "response":
        event("output", category="console", output="reverse request: %s\n" % request["success"])
        continue

    if command == "initialize":
        if scenario == "silent":
            continue
        if scenario == "early-initialized":
            event("initialized")
        if scenario == "split":
            data = response(request, supportsConfigurationDoneRequest=True)
            for i in range(0, len(data), 7):
                write(data[i:i + 7])
                time.sleep(0.001)
            continue
        if scenario == "wrong-types":
            write(b"Content-Length: 5\r\n\r\n{oops")
            write(frame([1, 2, 3]))
            write(frame({"type": "event"}))
            write(frame({"type": 7, "event": "stopped"}))
            write(frame({"type": "event", "event": "output", "body": "text"}))
            write(frame({"type": "response", "request_seq": "x", "success": "yes"}))
            write(frame({"type": "response", "request_seq": 999, "success": True}))
            write(frame({"type": "event", "event": "breakpoint", "body": {"breakpoint": [1]}}))
            write(frame({"type": "event", "event": "process", "body": {"systemProcessId": 1}}))
        capabilities = {"supportsConfigurationDoneRequest": scenario != "no-configuration-done", "supportTerminateDebuggee": True}
        if scenario == "filters":
            capabilities["exceptionBreakpointFilters"] = [{"filter": "all", "label": "All"}, {"filter": "uncaught", "label": "Uncaught", "default": True}, 7]
        respond(request, **capabilities)
    elif command in ("launch", "attach"):
        source = request["arguments"].get("source", source)
        if scenario == "launch-fails":
            write(frame(make({"type": "response", "request_seq": request["seq"], "command": command, "success": False, "message": "short", "body": {"error": {"id": 1, "format": "No program {path}.", "variables": {"path": "/x"}}}})))
            continue
        if scenario == "crash-at-launch":
            program = start_program()
            sys.stderr.write("Traceback: adapter bug\n")
            sys.stderr.flush()
            os._exit(1)
        if scenario in ("late-launch-response", "early-initialized"):
            pending_launch = request
        else:
            respond(request)
        if scenario != "early-initialized":
            event("initialized")
    elif command == "setBreakpoints":
        if scenario == "slow-breakpoints":
            continue
        breakpoints(request)
    elif command == "configurationDone":
        respond(request)
        if pending_launch:
            respond(pending_launch)
        if scenario in ("ignore-signals", "stubborn", "leak-program"):
            start_program()
        if scenario == "reverse-request":
            write(frame(make({"type": "request", "command": "runInTerminal", "arguments": {"args": ["rm"]}})))
            continue
        if scenario == "flood":
            chunk = b"".join(frame(make({"type": "event", "event": "output", "body": {"category": "stdout", "output": "x" * 100 + "\n"}})) for _ in range(200))
            while True:
                write(chunk)
        if scenario == "exits":
            event("output", category="stdout", output="hello\n")
            event("exited", exitCode=7)
            event("terminated")
            continue
        event("stopped", reason="breakpoint", threadId=1, allThreadsStopped=True)
    elif command == "threads":
        respond(request, threads=[{"id": 1, "name": "main"}, {"id": 2, "name": "worker"}])
    elif command == "stackTrace":
        if scenario == "stale":
            stack_request = request  # answered after the program was resumed
            continue
        respond(request, stackFrames=[{"id": 10, "name": "add", "line": 4, "column": 2, "source": {"path": source}}, {"id": 11, "name": "start", "line": 1, "column": 0, "source": {"path": "/x", "sourceReference": 5}}, "junk"])
    elif command == "scopes":
        respond(request, scopes=[{"name": "Locals", "variablesReference": 100, "expensive": False}])
    elif command == "variables":
        respond(request, variables=[{"name": "v%d" % i, "value": str(i), "type": "int", "variablesReference": 0} for i in range(1000)])
    elif command == "evaluate":
        if request["arguments"]["expression"] == "bad":
            respond(request, success=False, message="undeclared")
        else:
            respond(request, result="42", type="int", variablesReference=0)
    elif command == "next":
        if scenario == "step-fails":
            respond(request, success=False, message="cannot step")
        elif scenario == "stop-before-response":
            event("stopped", reason="step", threadId=2)
            respond(request)
        elif scenario == "stale":
            respond(request)
            respond(stack_request, stackFrames=[{"id": 10, "name": "gone", "line": 1, "column": 1}])
            event("stopped", reason="step", threadId=1)
        else:
            respond(request)
            event("stopped", reason="step", threadId=1)
    elif command == "continue":
        respond(request, allThreadsContinued=True)
    elif command == "pause":
        respond(request)
        event("stopped", reason="pause", threadId=1)
    elif command == "disconnect":
        if scenario == "stubborn":
            while True:
                time.sleep(1)
        if scenario == "ignore-signals":
            continue
        respond(request)
        break
    else:
        respond(request)
