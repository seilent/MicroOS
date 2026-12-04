import re

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

BLUEZ = "org.bluez"
BLUEZ_PATH = "/org/bluez"
DEVICE = "org.bluez.Device1"
AGENT_MANAGER = "org.bluez.AgentManager1"
PROPERTIES = "org.freedesktop.DBus.Properties"
REJECTED = "org.bluez.Error.Rejected"
PAIR_MS = 60000
CONNECT_MS = 30000
STOP_MS = 2000
PIN_BYTES = 16
OK, UNKNOWN, BAD_VALUE = "ok", "unknown", "bad value"
KINDS = {"RequestConfirmation": "confirm", "RequestAuthorization": "authorize", "AuthorizeService": "service",
         "RequestPasskey": "passkey", "RequestPinCode": "pin", "DisplayPasskey": "show-passkey",
         "DisplayPinCode": "show-pin"}
PASSKEY = re.compile(r"[0-9]{1,6}")
AGENT_XML = """
<node>
  <interface name="org.bluez.Agent1">
    <method name="Release"/>
    <method name="RequestPinCode"><arg type="o" direction="in"/><arg type="s" direction="out"/></method>
    <method name="DisplayPinCode"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
    <method name="RequestPasskey"><arg type="o" direction="in"/><arg type="u" direction="out"/></method>
    <method name="DisplayPasskey">
      <arg type="o" direction="in"/><arg type="u" direction="in"/><arg type="q" direction="in"/>
    </method>
    <method name="RequestConfirmation"><arg type="o" direction="in"/><arg type="u" direction="in"/></method>
    <method name="RequestAuthorization"><arg type="o" direction="in"/></method>
    <method name="AuthorizeService"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
    <method name="Cancel"/>
  </interface>
</node>
"""
AGENT_INFO = Gio.DBusNodeInfo.new_for_xml(AGENT_XML).interfaces[0]
UNTRUSTED = GLib.Variant("(ssv)", (DEVICE, "Trusted", GLib.Variant("b", False)))


def error_name(error):
    return Gio.DBusError.get_remote_error(error) or ""


def logged(what, log):
    def done(bus, result):
        try:
            bus.call_finish(result)
        except GLib.Error as error:
            log(f"{what} failed: {error_name(error) or error.message}")

    return done


def prop(proxy, name, default=None):
    value = None if proxy is None else proxy.get_cached_property(name)
    return default if value is None else value.unpack()


class Cache:
    def __init__(self, bus, name, path, changed, log):
        self.bus = bus
        self.name = name
        self.path = path
        self.changed = changed
        self.log = log
        self.manager = None
        self.owner = None

    def start(self):
        Gio.DBusObjectManagerClient.new(self.bus, Gio.DBusObjectManagerClientFlags.DO_NOT_AUTO_START, self.name,
                                        self.path, None, None, None, self.built)

    def built(self, _source, result):
        try:
            self.manager = Gio.DBusObjectManagerClient.new_finish(result)
        except GLib.Error as error:
            self.log(f"no {self.name} objects: {error.message}")
            return
        for name in ("object-added", "object-removed", "interface-added", "interface-removed",
                     "interface-proxy-properties-changed"):
            self.manager.connect(name, self.moved)
        self.manager.connect("notify::name-owner", self.owner_changed)
        self.owner_changed()

    def moved(self, *_args):
        self.changed()

    def appeared(self):
        pass

    def lost(self):
        pass

    def owner_changed(self, *_args):
        owner = self.manager.get_name_owner()
        if owner == self.owner:
            return
        if self.owner is not None:
            self.log(f"{self.name} left the bus")
            self.owner = None
            self.lost()
        self.owner = owner
        if owner is not None:
            self.log(f"{self.name} is on the bus")
            self.appeared()
        self.changed()

    def ready(self):
        return self.owner is not None

    def proxy(self, path, iface):
        return None if self.owner is None else self.manager.get_interface(path, iface)

    def objects(self, iface):
        if self.owner is None:
            return []
        found = [(obj.get_object_path(), obj.get_interface(iface)) for obj in self.manager.get_objects()]
        return sorted(((path, proxy) for path, proxy in found if proxy is not None), key=lambda item: item[0])


class Prompt:
    def __init__(self, kind, path, invocation, timer, device):
        self.kind = kind
        self.path = path
        self.invocation = invocation
        self.timer = timer
        self.paired = prop(device, "Paired", False)
        self.connected = prop(device, "Connected", False)


class Pairing:
    def __init__(self, path, done, restore):
        self.path = path
        self.done = done
        self.restore = restore


class Agent:
    def __init__(self, cache, path, capability, policy, sink, timeout_s, log, trace=None):
        self.cache = cache
        self.path = path
        self.capability = capability
        self.policy = policy
        self.sink = sink
        self.timeout_s = timeout_s
        self.log = log
        self.trace = trace or (lambda _message: None)
        self.prompts = {}
        self.last = 0
        self.pairing = None
        self.owed = set()

    def start(self):
        self.cache.bus.register_object(self.path, AGENT_INFO, self.call, None, None)

    def stop(self):
        if self.cache.owner is None:
            return
        pairing = self.pairing
        if pairing is not None and pairing.restore and self.unpaired(pairing.path):
            self.trace(f"{pairing.path}: Trusted back")
            try:
                self.cache.bus.call_sync(BLUEZ, pairing.path, PROPERTIES, "Set", UNTRUSTED, None,
                                         Gio.DBusCallFlags.NONE, STOP_MS, None)
            except GLib.Error as error:
                self.log(f"Set Trusted failed: {error_name(error) or error.message}")
        try:
            self.cache.bus.call_sync(BLUEZ, BLUEZ_PATH, AGENT_MANAGER, "UnregisterAgent",
                                     GLib.Variant("(o)", (self.path,)), None, Gio.DBusCallFlags.NONE, STOP_MS, None)
        except GLib.Error as error:
            self.log(f"UnregisterAgent failed: {error_name(error) or error.message}")

    def appeared(self):
        def defaulted(bus, result):
            try:
                bus.call_finish(result)
            except GLib.Error as error:
                self.log(f"RequestDefaultAgent failed: {error_name(error) or error.message}")
                return
            self.trace(f"default agent {self.path}")

        def registered(bus, result):
            try:
                bus.call_finish(result)
            except GLib.Error as error:
                self.log(f"RegisterAgent failed: {error_name(error) or error.message}")
                return
            self.trace(f"registered {self.path} {self.capability}")
            bus.call(BLUEZ, BLUEZ_PATH, AGENT_MANAGER, "RequestDefaultAgent", GLib.Variant("(o)", (self.path,)),
                     None, Gio.DBusCallFlags.NONE, -1, None, defaulted)

        owed, self.owed = self.owed, set()
        for path in sorted(owed):
            if not self.unpaired(path):
                continue
            self.trace(f"{path}: Trusted back")
            self.cache.bus.call(BLUEZ, path, PROPERTIES, "Set", UNTRUSTED, None, Gio.DBusCallFlags.NONE, -1, None,
                                logged("Set Trusted", self.log))
        self.cache.bus.call(BLUEZ, BLUEZ_PATH, AGENT_MANAGER, "RegisterAgent",
                            GLib.Variant("(os)", (self.path, self.capability)), None, Gio.DBusCallFlags.NONE, -1,
                            None, registered)

    def unpaired(self, path):
        device = self.cache.proxy(path, DEVICE)
        return device is not None and not prop(device, "Paired", False)

    def lost(self):
        pairing, self.pairing = self.pairing, None
        if pairing is not None:
            if pairing.restore:
                self.owed.add(pairing.path)
            pairing.done(False, None, None)
        self.close("gone")

    def moved(self):
        for ident in sorted(self.prompts):
            prompt = self.prompts.get(ident)
            if prompt is None or prompt.invocation is not None:
                continue
            device = self.cache.proxy(prompt.path, DEVICE)
            paired, connected = prop(device, "Paired", False), prop(device, "Connected", False)
            if paired and not prompt.paired:
                self.end(ident, "paired")
            elif device is None or (prompt.connected and not connected):
                self.end(ident, "disconnected")
            else:
                prompt.paired, prompt.connected = paired, connected

    def call(self, _bus, sender, _path, _iface, method, params, invocation):
        if self.cache.owner is None or sender != self.cache.owner:
            self.log(f"{method} rejected: not from {BLUEZ}")
            invocation.return_dbus_error(REJECTED, f"not from {BLUEZ}")
            return
        if method in ("Release", "Cancel"):
            if method == "Cancel":
                self.close("cancel")
            invocation.return_value(None)
            return
        args = params.unpack()
        kind = KINDS[method]
        choice, _space, reason = self.policy(method, args[0]).partition(" ")
        if choice == "ask":
            self.notify(self.open(kind, args[0], invocation), args)
        elif choice == "show" and kind.startswith("show-"):
            self.show(kind, args)
            invocation.return_value(None)
        elif choice == "accept" and kind in ("service", "show-passkey", "show-pin"):
            invocation.return_value(None)
        else:
            if choice != "reject":
                reason = f"policy answered {choice!r}"
            self.log(f"{method} rejected: {reason}" if reason else f"{method} rejected")
            invocation.return_dbus_error(REJECTED, reason or f"{method} is not supported")

    def open(self, kind, path, invocation):
        self.last += 1
        timer = GLib.timeout_add(int(self.timeout_s * 1000), self.expired, self.last)
        self.prompts[self.last] = Prompt(kind, path, invocation, timer, self.cache.proxy(path, DEVICE))
        return self.last

    def show(self, kind, args):
        found = [ident for ident, prompt in self.prompts.items()
                 if prompt.invocation is None and prompt.kind == kind and prompt.path == args[0]]
        if not found:
            self.notify(self.open(kind, args[0], None), args)
            return
        prompt = self.prompts[found[0]]
        GLib.source_remove(prompt.timer)
        prompt.timer = GLib.timeout_add(int(self.timeout_s * 1000), self.expired, found[0])
        self.notify(found[0], args)

    def notify(self, ident, args):
        prompt = self.prompts[ident]
        name = prop(self.cache.proxy(prompt.path, DEVICE), "Alias", "")
        self.sink.prompt(ident, prompt.kind, prompt.path, name, args[1] if len(args) > 1 else None,
                         args[2] if len(args) > 2 else None)

    def expired(self, ident):
        prompt = self.prompts.get(ident)
        if prompt is not None:
            prompt.timer = 0
            self.end(ident, "timeout")
        return False

    def end(self, ident, reason):
        prompt = self.prompts.pop(ident, None)
        if prompt is None:
            return
        if prompt.timer:
            GLib.source_remove(prompt.timer)
        if prompt.invocation is not None:
            prompt.invocation.return_dbus_error(REJECTED, "no answer" if reason == "timeout" else "closed")
        self.sink.closed(ident, prompt.path, reason)

    def close(self, reason):
        for ident in sorted(self.prompts):
            self.end(ident, reason)

    def answer(self, ident, accept, value=None):
        prompt = self.prompts.get(ident)
        if prompt is None or prompt.invocation is None:
            return UNKNOWN
        reply = None
        if accept and prompt.kind == "passkey":
            if not isinstance(value, str) or not PASSKEY.fullmatch(value):
                return BAD_VALUE
            reply = GLib.Variant("(u)", (int(value),))
        elif accept and prompt.kind == "pin":
            if not isinstance(value, str) or not value.isprintable() or not 1 <= len(value.encode()) <= PIN_BYTES:
                return BAD_VALUE
            reply = GLib.Variant("(s)", (value,))
        del self.prompts[ident]
        GLib.source_remove(prompt.timer)
        if accept:
            prompt.invocation.return_value(reply)
        else:
            prompt.invocation.return_dbus_error(REJECTED, "rejected")
        return OK

    def pair(self, path, trust_first, done):
        if self.pairing is not None or self.cache.owner is None:
            return False
        restore = trust_first and not prop(self.cache.proxy(path, DEVICE), "Trusted", False)
        pairing = Pairing(path, done, restore)
        self.pairing = pairing
        trusted = GLib.Variant("(ssv)", (DEVICE, "Trusted", GLib.Variant("b", True)))
        trust = ("Trusted", PROPERTIES, "Set", trusted, -1)
        bond = ("Pair", DEVICE, "Pair", None, PAIR_MS)
        connect = ("Connect", DEVICE, "Connect", None, CONNECT_MS)
        steps = (trust, bond, connect) if trust_first else (bond, trust, connect)

        def run(index):
            if index == len(steps):
                self.pairing = None
                done(True, None, None)
                return
            label, iface, method, args, timeout = steps[index]
            self.trace(f"{path}: {label}")

            def returned(bus, result):
                if self.pairing is not pairing:
                    return
                if method == "Pair":
                    self.close_shown(path)
                try:
                    bus.call_finish(result)
                except GLib.Error as error:
                    if method == "Pair" and pairing.restore:
                        self.untrust(pairing, error)
                        return
                    self.pairing = None
                    done(False, method, error)
                    return
                if method == "Pair":
                    pairing.restore = False
                run(index + 1)

            self.cache.bus.call(BLUEZ, path, iface, method, args, None, Gio.DBusCallFlags.NONE, timeout, None,
                                returned)

        run(0)
        return True

    def close_shown(self, path):
        for ident in sorted(self.prompts):
            prompt = self.prompts.get(ident)
            if prompt is not None and prompt.invocation is None and prompt.path == path:
                self.end(ident, "pair")

    def untrust(self, pairing, error):
        def restored(bus, result):
            logged("Set Trusted", self.log)(bus, result)
            if self.pairing is pairing:
                self.pairing = None
                pairing.done(False, "Pair", error)

        self.trace(f"{pairing.path}: Trusted back")
        self.cache.bus.call(BLUEZ, pairing.path, PROPERTIES, "Set", UNTRUSTED, None, Gio.DBusCallFlags.NONE, -1, None,
                            restored)
