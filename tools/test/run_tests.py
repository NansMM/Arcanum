#!/usr/bin/env python3
"""Arcanum test bench: a simulated WoW Forever mage (Lua 5.1), with the secret values of combat.

Usage: python tools/test/run_tests.py   (needs the "lupa" module: pip install lupa)

The simulated client is French by default (the mock's spell names are French, to prove the addon never
depends on English names); Game(pre='Mock.locale = "enUS"') simulates an English one.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ADDON = os.path.join(ROOT, "Arcanum").replace("\\", "/")
MOCK = os.path.join(HERE, "mock.lua").replace("\\", "/")
from lupa import lua51  # noqa: E402

FAILS = []

AB, AM, WRATH, AP, POM, FIREBALL, EUREKA = 400574, 25345, 1326079, 12042, 12043, 133, 1259817
EXPLOSION = 1449
BLAST_AURA = ('Mock.auras["Déflagration des Arcanes"] = '
              '{ spellId = 400574, applications = %d, duration = 8, expirationTime = Mock.now + 8 }')
CHAT_PREFIX = "|cffb07cffArcanum|r "


def check(cond, label):
    print(("  ok   " if cond else "  FAIL ") + label)
    if not cond:
        FAILS.append(label)


class Game:
    def __init__(self, pre=None, login=True):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.globals().dofile(MOCK)
        self.M = self.lua.globals().Mock
        if pre:
            self.lua.execute(pre)
        self.ns = self.M.load(ADDON, "Arcanum.toc", "Arcanum")
        self.M.fire("ADDON_LOADED", "Arcanum")
        if login:
            self.M.fire("PLAYER_LOGIN")
            self.M.fire("PLAYER_ENTERING_WORLD", True, False)
            self.M.advance(3.2)   # past the guard delay that follows a loading screen

    @property
    def S(self):
        return self.ns.State

    def buffed(self):
        """The character arrives buffed: no reminder before combat."""
        self.run('Mock.auras["Intelligence des Arcanes"] = { spellId = 1459, applications = 0, duration = 1800, expirationTime = Mock.now + 1800 }')
        self.run('Mock.auras["Armure du mage"] = { spellId = 6117, applications = 0, duration = 1800, expirationTime = Mock.now + 1800 }')
        self.run('Mock.fire("UNIT_AURA", "player", {})')

    def run(self, code):
        return self.lua.execute(code)

    def errors(self):
        return list(self.M.errors.values())

    def chat(self):
        """Everything the addon has printed to the chat window, without its "Arcanum" prefix."""
        return [line.replace(CHAT_PREFIX, "", 1) for line in self.M.chat.values()]

    def slash(self, msg):
        """Types "/arc <msg>"; returns the lines the addon printed in answer."""
        before = len(self.chat())
        self.lua.globals().SlashCmdList.ARCANUM(msg)
        return self.chat()[before:]

    def sound_files(self):
        """The sound files the addon has asked the game to play, by file name."""
        return [path.split("\\")[-1] for path in (self.M.soundFiles or {}).values()]

    def spoken(self):
        """What the addon has asked the game's text-to-speech voice to say."""
        return list(self.M.spoken.values())

    def fight(self):
        self.M.target = True
        self.M.setCombat(True)
        self.M.advance(0.2)

    def cast(self, spell, wait=0.3):
        self.M.cast(spell)
        self.M.advance(wait)


def no_errors(g, label):
    errs = g.errors()
    check(len(errs) == 0 and (g.ns.errorCount or 0) == 0, "%s: no Lua errors" % label)
    for e in errs[:8]:
        print("        ", e)


# ---------------------------------------------------------------------- locale keys read from the sources
LUA_STRING = r'"((?:[^"\\\n]|\\.)*)"'
L_LITERAL = re.compile(r'(?<![A-Za-z0-9_])L\[\s*' + LUA_STRING + r'\s*\]')
L_INDIRECT = re.compile(r'(?<![A-Za-z0-9_])L\[\s*(?!["\s])')


def lua_code(text):
    """Lua source without its comments; string literals are left untouched."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c in "\"'":                                  # a string: copied as is, up to its closing quote
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("--", i):
            long = re.match(r"--\[(=*)\[", text[i:])
            if long:                                    # --[[ block comment ]]
                end = text.find("]" + long.group(1) + "]", i)
                i = n if end < 0 else end + len(long.group(1)) + 2
            else:                                       # -- comment, up to the end of the line
                end = text.find("\n", i)
                i = n if end < 0 else end
        else:
            out.append(c)
            i += 1
    return "".join(out)


def lua_unescape(s):
    """The value of a Lua string literal, given what is written between its quotes."""
    simple = {"n": b"\n", "t": b"\t", "r": b"\r", "a": b"\a", "b": b"\b", "f": b"\f", "v": b"\v"}
    out = bytearray()
    i = 0
    while i < len(s):
        if s[i] != "\\":
            out += s[i].encode("utf-8")
            i += 1
            continue
        digits = re.match(r"\d{1,3}", s[i + 1:])
        if digits:                                      # \194\160: a byte, by its decimal value
            out.append(int(digits.group(0)))
            i += 1 + len(digits.group(0))
        else:                                           # \" \\ \n …
            out += simple.get(s[i + 1], s[i + 1].encode("utf-8"))
            i += 2
    return out.decode("utf-8")


def lua_table(code, name):
    """The text of `local <name> = { … }` in comment-free Lua code, braces included."""
    start = re.search(r"\blocal\s+%s\s*=\s*\{" % re.escape(name), code)
    if not start:
        raise ValueError("table %s not found" % name)
    i, depth = start.end() - 1, 0
    while i < len(code):
        c = code[i]
        if c in "\"'":
            j = i + 1
            while j < len(code) and code[j] != c:
                j += 2 if code[j] == "\\" else 1
            i = j
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return code[start.end() - 1:i + 1]
        i += 1
    raise ValueError("table %s is not closed" % name)


# Strings that reach L[...] through a variable: file -> { expression inside L[...]: (table, pattern) }.
INDIRECT_KEYS = {
    "UI/Hud.lua": {
        "def.say": ("PROC_SOUND", r"\bsay\s*=\s*" + LUA_STRING),    # the word the game voice says
        "s[2]": ("SOUNDS", LUA_STRING),                             # the names of the game sounds on offer
    },
    "UI/Options.lua": {
        "SOUND_LABEL[key]": ("SOUND_LABEL", LUA_STRING),            # the proc named by /arc sound
        "line": ("HELP", LUA_STRING),                               # the help lines
        "FOLLOWED_LABEL[key]": ("FOLLOWED_LABEL", LUA_STRING),      # the procs the Cooldown Manager does not track
    },
}


def locale_keys_used():
    """Every key the addon passes to L[...]: (keys, indirect lookups this function does not know)."""
    used, unknown = set(), []
    for folder, dirs, files in os.walk(ADDON):
        dirs[:] = [d for d in dirs if d != "Locales"]
        for name in sorted(files):
            if not name.endswith(".lua"):
                continue
            path = os.path.join(folder, name)
            rel = os.path.relpath(path, ADDON).replace("\\", "/")
            with open(path, encoding="utf-8") as fh:
                code = lua_code(fh.read())
            used.update(lua_unescape(m.group(1)) for m in L_LITERAL.finditer(code))
            known = INDIRECT_KEYS.get(rel, {})
            for m in L_INDIRECT.finditer(code):
                depth, j = 1, m.end()
                while j < len(code) and depth > 0:      # up to the bracket that closes L[
                    depth += {"[": 1, "]": -1}.get(code[j], 0)
                    j += 1
                expr = code[m.end():j - 1].strip()
                if expr not in known:
                    unknown.append("%s: L[%s]" % (rel, expr))
            for table, pattern in known.values():
                used.update(lua_unescape(s) for s in re.findall(pattern, lua_table(code, table)))
    return used, unknown


def main():
    print("Startup")
    g = Game()
    check(g.ns.started is True, "the HUD starts for a mage")
    check(g.M.named["ArcanumHUD"] is not None, "the ArcanumHUD frame exists")
    sp = g.ns.Spells
    check(sp.Known("blast") and sp.Known("wrath") and sp.Known("missiles"), "rotation spells recognised by their French names")
    check(sp.Best("missiles") == AM, "the highest rank of Arcane Missiles is kept (rank 8)")
    check(sp.KeyOf(5144) == "missiles", "a lower rank is tied to the same spell")
    check(not sp.Known("pyro"), "Pyroblast not learned: the Fire variant is ignored")
    check(sp.Known("eureka") and sp.Best("eureka") == EUREKA, "Eureka (gnome racial) recognised")
    no_errors(g, "startup")

    other = Game(pre='Mock.class = "WARRIOR"')
    check(not other.ns.started, "the addon stays asleep on a warrior")
    said = other.slash("")
    check(not other.ns.started and said == ["est fait pour les mages. Tape /arc demo pour voir le HUD quand même."],
          "/arc does not start the HUD on another class, and says why")
    other.slash("demo")
    other.M.advance(3)
    check(other.ns.started and other.S.demo, "/arc demo works on any class")
    no_errors(other, "warrior")

    print("Out of combat: the truth comes from the auras")
    g.cast(AB)
    check(g.S.stacks == 1 and g.S.stacksSource == "aura", "1 charge read from the aura")
    g.cast(AB)
    g.cast(AB)
    check(g.S.stacks == 3, "3 charges read from the aura")
    learn = g.ns.db.learn
    check(learn.abRef == 1.0, "Arcane Blast base cost learned, relative to Frostbolt's (100 / 100)")
    check(not learn.costTracks, "the extra cost per charge is not learned from a cost read right after a cast")
    g.M.advance(1.0)
    check(learn.costTracks is True and abs(learn.abStep - 1.0) < 0.01,
          "a moment later, once the cost has followed: extra cost per charge learned (+100 %)")
    check(learn.abWindow == 18, "charge window learned at the first charge (18 s)")
    check(learn.abRefresh is False, "seen out of combat: a later Arcane Blast does not extend the window")
    g.M.advance(16.0)
    g.M.expire()
    g.M.advance(0.3)
    check(g.S.stacks == 3, "17 s after the first Arcane Blast: the charges are still there")
    g.M.advance(1.0)
    g.M.expire()
    g.M.advance(0.3)
    check(g.S.stacks == 0, "the charges drop 18 s after the first Arcane Blast")

    print("In combat: auras hidden, charges tracked from the spells cast")
    g.fight()
    check(g.S.restricted is True, "auras are secret in combat")
    t0 = g.M.now
    for i in range(1, 5):
        g.cast(AB)
        check(g.S.stacks == i, "Arcane Blast %d: %d charge(s)" % (i, i))
    check(g.S.stacksSource == "casts", "source: spells cast")
    g.cast(AB)
    check(g.S.stacks == 4, "never more than 4 charges")
    g.cast(EUREKA)
    check(g.S.eureka.active and g.S.eureka.source == "casts", "Eureka cast: active, known from the cast")
    g.cast(POM)
    check(g.S.pom.active and g.S.pom.source == "casts", "Presence of Mind cast: active, known from the cast")
    g.cast(WRATH)
    check(not g.S.pom.active, "Presence of Mind spent by Arcane Wrath (a spell with a cast time)")
    check(g.S.stacks == 4, "Arcane Wrath does not consume the charges")
    g.cast(FIREBALL)
    g.cast(AM)
    check(g.S.stacks == 4, "Fireball and Arcane Missiles do not consume the charges")
    g.M.advance(t0 + 17.6 - g.M.now)
    g.M.expire()
    check(g.S.stacks == 4, "17.6 s after the first Arcane Blast: 4 charges")
    g.M.advance(0.8)
    g.M.expire()
    g.M.advance(0.3)
    check(g.S.stacks == 0, "the 18 s window is not extended by the following Arcane Blasts")

    print("In combat: procs seen through the cost of spells")
    g.cast(AB)
    g.M.proc("Barrage de projectiles", 400588)
    g.M.advance(0.3)
    check(g.S.barrage.active and g.S.barrage.source == "cost", "Missile Barrage detected (Arcane Missiles are free)")
    badge = g.run("for _, f in ipairs(Mock.ns.Hud.procs) do if f.def.key == 'barrage' then return f end end")
    check(badge.on is True and badge._shown is True and badge.total == 15 and badge.arc.time._text == "14" and badge._points[1][4] > 0,
          "Missile Barrage arc shown on the right of the character, with its 15 s")
    check(not g.S.clear.active, "no false Clearcasting alert")
    g.M.proc("Idées claires", 12536)
    g.M.advance(0.3)
    check(g.S.clear.active and g.S.clear.source == "cost", "Clearcasting detected (everything is free)")
    check(g.S.barrage.active, "Missile Barrage stays known during Clearcasting")
    g.cast(AM)
    g.M.proc("Idées claires", 12536)
    g.M.advance(0.3)
    g.M.proc("Barrage de projectiles", 400588)
    g.M.advance(0.3)
    g.cast(AB)
    check(not g.S.clear.active, "Clearcasting spent")
    check(g.S.barrage.active, "Missile Barrage still there")
    g.cast(AM)
    check(not g.S.barrage.active, "Missile Barrage spent by Arcane Missiles")
    g.M.advance(1.0)
    check(not g.S.barrage.active, "no ghost Missile Barrage coming back")
    check(badge.on is False and badge._shown is False, "Missile Barrage arc removed")
    check(g.S.stacks == 2, "2 charges, counted despite the procs")

    print("In combat: Arcane Missiles channel, one volley after another")
    g.M.proc("Barrage de projectiles", 400588)
    g.M.advance(0.3)
    check(g.S.barrage.active, "Missile Barrage active")
    g.M.channel(AM, 5, 0.5)
    g.M.advance(1.0)
    check(not g.S.barrage.active, "five volleys: Missile Barrage is spent once, and no ghost comes back")
    g.M.proc("Barrage de projectiles", 400588)
    g.M.channel(AM, 3, 0.5)
    g.M.proc("Barrage de projectiles", 400588)               # a volley triggers a new one
    g.M.advance(1.0)
    check(g.S.barrage.active, "Missile Barrage triggered again during the channel: it shows up again")
    g.cast(AM)
    g.M.advance(1.0)

    print("Loading screen: no false alert")
    z = Game()
    z.fight()
    z.cast(AB)
    z.run('Mock.fire("PLAYER_ENTERING_WORLD", false, true)')
    z.run('Mock.freeMeansNil = true; for id, sp in pairs(Mock.spells) do sp.saved, sp.cost = sp.cost, sp.cost and 0 end')
    z.M.advance(1.0)
    check(not z.S.clear.active, "costs missing right after a loading screen: no Clearcasting announced")
    z.run('for id, sp in pairs(Mock.spells) do sp.cost = sp.saved end')
    z.M.advance(3.0)
    check(not z.S.clear.active, "costs back: still nothing")
    no_errors(z, "loading screen")

    print("In combat: number of charges read from the cost")
    g.cast(AB)
    check(g.S.stacks == 3, "3 charges")
    g.run(BLAST_AURA % 2)                                    # the game has 2, the addon counts 3
    g.M.advance(1.5)
    check(g.S.stacks == 2 and g.S.stacksSource == "cost", "gap corrected: 2 charges read from the cost")
    g.run('Mock.auras["Déflagration des Arcanes"] = nil')   # the game removes them without the addon seeing a spell
    g.M.advance(1.5)
    check(g.S.stacks == 0, "charges removed by the game: seen when the cost is back to its base")
    g.run(BLAST_AURA % 3)
    g.M.advance(1.5)
    check(g.S.stacks == 3, "charges there without any spell seen (reload in combat): read from the cost")
    g.M.advance(8.5)
    g.M.expire()
    g.M.advance(0.5)
    check(g.S.stacks == 0, "charges expired")

    print("In combat: Arcane Power, Presence of Mind")
    g.cast(AP)
    check(g.S.power.active, "Arcane Power active after the cast")
    g.cast(POM)
    check(g.S.pom.active, "Presence of Mind active")
    g.cast(AB)
    check(not g.S.pom.active, "Presence of Mind spent by a spell with a cast time")
    check(g.S.stacks == 1, "Arcane Power (reduced cost) does not distort the charges")
    g.M.advance(15.5)
    g.M.expire()
    g.M.advance(0.3)
    check(not g.S.power.active, "Arcane Power over after 15 s")
    no_errors(g, "combat")

    print("Charges: the cases that used to go wrong")
    blast = 'Mock.auras["Déflagration des Arcanes"] = { spellId = 400574, applications = %d, duration = 8, expirationTime = Mock.now + 8 }'
    c1 = Game(pre="Mock.costAware = false")
    c1.M.target = True
    c1.cast(AB, 1.0)
    c1.cast(AB, 1.0)
    c1.run('Mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", 400574)')   # the cast that pulls…
    c1.M.setCombat(True)                                                            # …combat hides the aura
    c1.run(blast % 3)
    c1.M.advance(2.0)
    check(c1.S.stacks == 3, "chain pull: charges left from the last fight, plus the Arcane Blast that pulls")
    no_errors(c1, "chain pull")

    c2 = Game(pre="Mock.costLag = 0.4")   # the game updates the cost a moment after the aura
    c2.M.target = True
    c2.cast(AB, 1.5)
    c2.M.cast(AB)
    c2.M.advance(0.05)
    c2.M.setCombat(True)
    c2.M.advance(3.0)
    check(c2.S.stacks == 2 and abs((c2.ns.db.learn.abStep or 1) - 1.0) < 0.01,
          "pull right after an Arcane Blast: nothing is learned from the cost the game has not updated yet")

    c3 = Game(pre="Mock.costLag = 0.4")
    c3.M.target = True
    for _ in range(4):
        c3.cast(AB, 0.5)
    c3.M.advance(c3.S.stacksExpire - c3.M.now + 0.06)
    c3.M.expire()
    c3.M.advance(0.1)
    c3.M.setCombat(True)
    for _ in range(4):
        c3.cast(AB, 0.3)
    c3.M.advance(2.0)
    check(c3.S.stacks == 4 and c3.ns.db.learn.abRef == 1.0,
          "pull right after the window ended: the base cost is not learned from the cost of four charges")

    c4 = Game()
    c4.M.target = True
    c4.cast(AB, 1.0)
    c4.M.advance(19); c4.M.expire(); c4.M.advance(1)
    c4.M.setCombat(True)
    for _ in range(4):
        c4.cast(AB, 0.3)
    c4.run('Mock.costMod = 0.8; Mock.fire("SPELL_UPDATE_USABLE")')   # Power Infusion: every spell 20 % cheaper
    c4.M.advance(2.0)
    check(c4.S.stacks == 4, "a cost modifier the addon does not know (Power Infusion) does not change the count")
    c4.run("Mock.costMod = 1")
    no_errors(c4, "unknown cost modifier")

    c5 = Game()
    c5.M.target = True
    c5.cast(AB, 1.0)
    c5.M.advance(19); c5.M.expire(); c5.M.advance(1)
    c5.ns.db.learn.dur.power = 10      # Arcane Power lasts longer than the addon believes
    c5.M.setCombat(True)
    c5.cast(AP, 0.3)
    c5.cast(AB, 0.3)
    c5.cast(AB, 0.3)
    c5.M.advance(11)
    check(c5.S.stacks == 2, "Arcane Power still up after the duration the addon learned: the count holds")
    c5.slash("diag")
    report = c5.M.named["ArcanumDiag"].text
    check("charges lues sur le coût, dernière lecture : 2.00" in report, "the diagnostics show the last count read from the cost")

    c6 = Game(pre="Mock.costAware = false; Mock.blastRefresh = true")   # a client where each cast extends the window
    c6.M.target = True
    c6.cast(AB, 3.0)
    c6.cast(AB, 1.0)
    check(c6.ns.db.learn.abRefresh is True, "seen out of combat: on this client a later Arcane Blast extends the window")
    c6.M.advance(19); c6.M.expire(); c6.M.advance(1)
    c6.M.setCombat(True)
    c6.cast(AB, 10)
    c6.cast(AB, 10)
    c6.M.expire()
    c6.M.advance(0.3)
    check(c6.S.stacks == 2, "in combat, 20 s after the first charge: still 2, as in the game")
    no_errors(c6, "extended window")

    old = Game(pre='ArcanumDB = { version = 6, learn = { abBase = 500, abStep = 0.5, costTracks = true, abWindow = 18 } }')
    l = old.ns.db.learn
    check(l.abBase is None and l.abStep is None and not l.costTracks and l.abWindow == 18 and old.ns.db.version == 10,
          "upgrade to 2.2: costs learned the old way are dropped (learned again), the window is kept")

    c7 = Game()   # charges before the pull; in combat the window ends and opens again
    c7.M.target = True
    c7.cast(AB, 2.0)
    c7.cast(AB, 1.0)
    c7.M.setCombat(True)
    c7.M.advance(17.5); c7.M.expire(); c7.M.advance(0.5)
    for _ in range(3):
        c7.cast(AB, 2.0)
    c7.M.setCombat(False)
    c7.M.advance(0.5)
    check(c7.ns.db.learn.abRefresh is False,
          "a window that ended and opened again during a fight is not taken for a window extended by each cast")
    c7.M.advance(19); c7.M.expire(); c7.M.advance(1)
    c7.M.setCombat(True)
    c7.M.advance(0.2)
    first = c7.M.now
    c7.cast(AB, 2.0)
    c7.cast(AB, 3.0)
    check(abs(c7.S.stacksExpire - (first + 18)) < 0.1, "next fight: the window still ends 18 s after the first charge")
    no_errors(c7, "window across a fight")

    wrong = Game(pre='ArcanumDB = { version = 7, learn = { abRefresh = true, abWindow = 18 } }')
    check(wrong.ns.db.learn.abRefresh is None and wrong.ns.db.version == 10,
          "upgrade to 2.2.1: whether the window is extended is learned again (2.2.0 could learn it wrong)")

    print("Presence of Mind spent by the spell that starts the fight")
    pp = Game()
    pp.buffed()
    pp.M.target = True
    pp.cast(POM, 1.0)
    check(pp.S.pom.active and pp.S.pom.source == "aura", "Presence of Mind read from its aura before the pull")
    pp.M.cast(AB)               # the instant Arcane Blast that pulls…
    pp.M.setCombat(True)        # …and combat hides the auras before Arcanum reads them again
    pp.M.advance(0.5)
    check(not pp.S.pom.active and not pp.ns.Hud.pomIcon._shown,
          "the pulling spell spends Presence of Mind: its icon goes away at once")
    pp.M.setCombat(False)
    pp.M.advance(1.5)
    check(not pp.S.pom.active, "after the fight the aura confirms it: Presence of Mind stays off")
    pq = Game()
    pq.buffed()
    pq.M.target = True
    pq.cast(POM, 1.0)
    pq.run('Mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", %d)' % AB)   # the game removes the aura late
    pq.M.advance(0.5)
    check(not pq.S.pom.active, "out of combat, an aura the game has not removed yet does not light it again")
    pq.M.advance(1.0)
    check(pq.S.pom.active, "an aura still there a second after the spell is the truth: shown again")
    no_errors(pq, "Presence of Mind spent")

    print("Times left written as the game's buff frame writes them")
    tg = Game()
    tg.buffed()
    tg.M.target = True
    tg.cast(AB, 5.3)                                    # 12.7 s left on the charge window
    check(tg.ns.Hud.barText._text == "12 s", "charges: 12.7 s left is written 12 s, as in the buff frame")
    tg.M.proc("Barrage de projectiles", 44401, 15)
    tg.M.advance(2.3)                                   # 12.7 s left on the proc
    mb = [f for f in tg.ns.Hud.procs.values() if f["def"].key == "barrage"][0]
    check(mb.arc.time._text == "12", "proc: 12.7 s left is written 12")
    tg.cast(EUREKA, 0.4)                                 # 7.6 s left on Eureka
    check(tg.ns.Hud.eurekaIcon.time._text == "7", "Eureka: 7.6 s left is written 7")
    tg.cast(POM, 0.3)
    check(tg.ns.Hud.pomIcon.time is None, "Presence of Mind has no time left to write")
    no_errors(tg, "times left")

    print("Charge crystals: one per charge")
    t = Game()
    crystals = lambda: len([f for f in t.ns.Hud.crystals.values() if f._shown])
    t.fight()
    t.M.advance(0.2)
    check(crystals() == 0, "no charge: no crystal shown")
    t.cast(EXPLOSION)
    check(t.S.stacks == 0 and crystals() == 0, "Arcane Explosion builds no charge")
    t.cast(AB)
    check(crystals() == 1, "1 charge: a single crystal shown")
    t.cast(AB)
    t.cast(AB)
    t.cast(AB)
    t.M.advance(0.3)
    check(t.S.stacks == 4 and crystals() == 4, "4 charges: one crystal per charge")
    no_errors(t, "charge crystals")

    print("Reminders before combat")
    r2 = Game()
    r2.M.advance(1.2)
    check(list(r2.S.reminders.values()) == ["intellect", "magearmor"], "Arcane Intellect and armor missing")
    shown = [f for f in r2.ns.Hud.reminders.values() if f.key]
    check(len(shown) == 2 and all(f._shown for f in shown) and all(f._points[1][5] < 0 for f in shown)
          and r2.ns.Hud.prep._alpha > 0.9, "two reminders shown below the character")
    r2.buffed()
    r2.run('Mock.items[8079] = nil; Mock.items[8076] = nil; Mock.fire("BAG_UPDATE_DELAYED")')
    r2.M.advance(1.2)
    check(list(r2.S.reminders.values()) == ["water", "food"], "buffed but without conjured water or food: two reminders")
    r2.run('Mock.items[1179] = 5; Mock.fire("BAG_UPDATE_DELAYED")')
    r2.M.advance(1.2)
    check(list(r2.S.reminders.values()) == ["water", "food"], "bought water does not count: it has to be conjured")
    r2.run('Mock.items[5350] = 10; Mock.fire("BAG_UPDATE_DELAYED")')
    r2.M.advance(1.2)
    check(list(r2.S.reminders.values()) == ["food"], "conjured water of a low rank: it counts, the reminder goes away")
    r2.run('Mock.items[22895] = 5; Mock.items[8008] = nil; Mock.fire("BAG_UPDATE_DELAYED")')
    r2.M.advance(1.2)
    check(list(r2.S.reminders.values()) == ["gemspell"], "food conjured, but no mana gem left: mana gem reminder")
    gem = [f for f in r2.ns.Hud.reminders.values() if f.key][0]
    check(gem._shown is True and gem.icon._tex == 130054, "the reminder carries the icon of the spell that conjures the gem")
    r2.run('Mock.items[8007] = 1; Mock.fire("BAG_UPDATE_DELAYED")')
    r2.M.advance(1.2)
    check(list(r2.S.reminders.values()) == ["gemspell"], "a gem of a lower rank is not enough: the best one is still to conjure")
    r2.run('Mock.items[8008] = 1; Mock.fire("BAG_UPDATE_DELAYED")')
    r2.M.advance(2.5)
    check(len(list(r2.S.reminders.values())) == 0 and r2.ns.Hud.prep._alpha == 0, "everything is ready: no reminder")
    r2.run('Mock.resting = true; Mock.auras["Armure du mage"] = nil; Mock.fire("UNIT_AURA", "player", {})')
    r2.M.advance(1.5)
    check(list(r2.S.reminders.values()) == ["magearmor"] and r2.ns.Hud.prep._alpha == 0,
          "resting in a city: the reminder waits, without showing")
    r2.run('Mock.resting = false')
    r2.M.advance(0.8)
    check(r2.ns.Hud.prep._alpha > 0.9, "out of the city: the reminder shows")
    r2.fight()
    r2.M.advance(1.2)
    check(len(list(r2.S.reminders.values())) == 0, "in combat: no reminder (auras are hidden)")
    no_errors(r2, "reminders")

    print("In-game checks recorded for the diagnostics")
    v = Game(pre='Mock.neverSecret["Présence spirituelle"] = true')
    v.fight()
    v.cast(AB)
    checks = v.ns.db.learn.checks
    check(checks.mana == "secret" and checks.usable == "readable" and checks.cooldown == "secret",
          "mana secret, \"usable\" readable, cooldowns secret: observed in combat")
    v.M.proc("Barrage de projectiles", 400588)
    v.cast(POM)
    v.M.channel(AM, 3, 0.5)
    v.M.advance(0.5)
    check(v.S.pom.active and v.S.pom.source == "aura",
          "Presence of Mind, whose aura stays readable in combat, is kept through Arcane Missiles")
    v.slash("diag")
    report = v.M.named["ArcanumDiag"].text
    check("VÉRIFICATIONS EN JEU" in report and "mana du joueur : caché" in report
          and "mana insuffisant » : lisible" in report,
          "the diagnostics report the in-game checks, in the client's language")
    check("cast missiles x3" in report, "log: the volleys of a channel fit on one line")
    v.cast(WRATH)
    check(not v.S.pom.active, "Arcane Wrath then spends it: its aura is gone")
    no_errors(v, "in-game checks")

    print("Presence of Mind cast before combat")
    pm = Game()
    pm.M.target = True
    pm.M.advance(0.3)
    pm.cast(POM)                                             # out of combat: the aura is read
    check(pm.S.pom.active and pm.S.pom.source == "aura", "Presence of Mind read from its aura")
    pm.cast(WRATH)                                           # it goes away with Arcane Wrath…
    pm.M.setCombat(True)                                     # …and combat starts: the aura can no longer be read
    pm.M.advance(0.3)
    pm.cast(AB)
    check(not pm.S.pom.active, "in combat, the spell cast ends Presence of Mind (it does not stay \"active\")")
    no_errors(pm, "Presence of Mind")

    print("Around the character: procs, charges, Presence of Mind")
    f = Game()
    hud = f.ns.Hud
    proc = lambda key: f.run("for _, b in ipairs(Mock.ns.Hud.procs) do if b.def.key == '%s' then return b end end" % key)
    left, right = proc("clear"), proc("barrage")
    check(left._points[1][4] == -150 and right._points[1][4] == 150 and left._points[1][5] == 0,
          "Clearcasting on the left of the character, Missile Barrage on the right")
    f.fight()
    f.M.advance(0.3)
    check(hud.fight._alpha > 0.9 and not left._shown and not right._shown, "in combat without a proc: the sides stay empty")
    check(not any(c._shown for c in hud.crystals.values()) and hud.bar._alpha == 0, "no charge: neither crystals nor bar")
    f.cast(AB)
    shown = [c for c in hud.crystals.values() if c._shown]
    check(f.S.stacks == 1 and len(shown) == 1 and all(c._points[1][5] > 100 for c in shown),
          "one charge: a crystal appears above the character")
    check(hud.bar._alpha == 1 and hud.barText._text in ("18 s", "17 s"), "below the crystals, the bar of their window and its seconds")
    pom, eur, power = hud.pomIcon, hud.eurekaIcon, hud.powerIcon
    check(pom.on is False and pom._alpha == 0 and eur.on is False and eur._alpha == 0,
          "neither Presence of Mind nor Eureka: nothing above the charges")
    f.cast(EUREKA)
    f.M.advance(0.4)
    check(f.S.eureka.active and eur.on is True and eur._alpha > 0.9 and eur.icon._tex == 130817 and eur.cd._cd[2] == 8,
          "Eureka active: its icon shows, with its 8 s")
    check(eur._points[1][4] == 0 and eur._points[1][5] > shown[0]._points[1][5], "above the charges, centred")
    f.cast(POM)
    f.M.advance(0.4)
    check(f.S.pom.active and pom.on is True and pom._alpha > 0.9 and pom.icon._tex == 130043
          and pom._points[1][5] > shown[0]._points[1][5], "Presence of Mind active: its icon shows above the charges")
    check(pom._points[1][4] == -28 and eur._points[1][4] == 28, "both active: side by side")
    f.cast(WRATH)
    f.M.advance(0.6)
    check(not f.S.pom.active and pom.on is False and pom._alpha == 0, "spent by Arcane Wrath: the icon goes away")
    check(eur.on is True and eur._points[1][4] == 0, "Eureka, still active, moves back to the centre")
    f.M.advance(7)
    check(not f.S.eureka.active and eur.on is False and eur._alpha == 0, "Eureka over: its icon goes away")
    check(power.on is False and power._alpha == 0, "Arcane Power not cast: no icon")
    f.cast(AP)
    f.M.advance(0.4)
    check(f.S.power.active and power.on is True and power._alpha > 0.9 and power.icon._tex == 130042
          and power.cd._cd[2] == 15 and power._points[1][4] == 0 and power._points[1][5] > shown[0]._points[1][5],
          "Arcane Power active: its icon shows above the charges, centered, with its 15 s")
    f.M.advance(15.5)
    check(not f.S.power.active and power.on is False and power._alpha == 0, "Arcane Power over: its icon goes away")
    played = lambda name: f.sound_files().count(name + ".ogg")
    check(played("burst") == 0, "no burst sound any more")
    f.M.proc("Barrage de projectiles", 400588)
    f.M.advance(0.6)
    check(played("barrage") == 1, "Missile Barrage has its sound")
    check(f.S.barrage.active and right.on is True and right._shown is True and right.total == 15 and right.arc._shown is True
          and right.round._shown is False, "Missile Barrage shows on the right: its arc and its 15 s, without the icon")
    check(left.on is False, "nothing on the left as long as there is no Clearcasting")
    f.M.proc("Idées claires", 12536)
    f.M.advance(0.3)
    check(left.arc.echo._tex == 449486 and 0 < left.arc.echo._alpha < 0.8 and left.arc.echo._w > left.arc.unlit._w,
          "when the proc fires, the light wave is an echo of its arc, growing wider")
    check(right.arc.echo._alpha == 0, "the wave of Missile Barrage, which fired earlier, has faded out")
    check(left.on is True and left._shown is True and right.on is True, "Clearcasting shows on the left at the same time")
    check(left.arc.lit._tex == 449486 and right.arc.lit._tex == 449486 and left.arc.unlit._tex == 449486,
          "the arc: the game's rune arc, by its file id")
    check(left.arc.lit._desat is True and not right.arc.lit._desat,
          "the same arc on both sides: greyed and tinted for Clearcasting, as is for Missile Barrage")
    check(abs(left.arc.unlit._h - 256) < 12 and abs(left.arc.unlit._w - 128) < 6 and left.arc._points[1][4] == 0
          and left.arc.time._points[1][4] > 0 > right.arc.time._points[1][4],
          "large arcs in place of the icons, the seconds inside their curve, toward the character")
    said = f.slash("decor")
    check(f.ns.db.zones.clear.form == "icon" and f.ns.db.zones.heat.form == "icon" and left.arc._shown is False
          and right.arc._shown is False and left._shown is True and left.round._shown is True and left.round.icon._tex == 130536
          and right.round.icon._tex == 130588 and right.round.cd._cd[2] == 15 and right.round._w == 64
          and said == ["procs affichés en icônes de sorts."], "/arc decor: the procs become icons, with their time left")
    said = f.slash("decor")
    check(f.ns.db.zones.clear.form == "arc" and left.arc._shown is True and left.round._shown is False
          and said == ["procs affichés en arcs de runes."], "/arc decor again: back to the arcs")
    f.M.advance(0.8)
    check(left.arc.echo._alpha == 0 and right.arc.echo._alpha == 0, "once the wave has passed, only the arc is left")
    f.run('Mock.ns.Set("spread", 200)')
    check(left._points[1][4] == -200 and right._points[1][4] == 200, "spread setting: the zones move away from the character")
    f.slash("ecart 120")
    check(f.ns.db.spread == 120 and left._points[1][4] == -120, "/arc ecart 120 (French alias of spread): the zones move closer")
    said = f.slash("ecart 20")
    check(f.ns.db.spread == 120 and said == ["écartement entre 80 et 320, par exemple /arc ecart 150."],
          "/arc ecart 20: out of range, refused")
    f.run('Mock.ns.SetZone("barrage", "show", false)')
    f.M.advance(0.6)
    check(right.on is False and not right._shown and left._shown is True, "Missile Barrage turned off: its arc goes away, Clearcasting stays")
    f.run('Mock.ns.SetZone("barrage", "show", true)')
    f.M.setCombat(False)
    f.run('Mock.auras = {}; Mock.fire("UNIT_AURA", "player", {})')
    f.slash("demo")
    sides, charges, pom_seen, eur_seen, power_seen = set(), set(), False, False, False
    demo_sounds = len(f.sound_files())
    for _ in range(240):
        f.M.advance(0.05)
        pom_seen = pom_seen or pom.on is True
        eur_seen = eur_seen or eur.on is True
        power_seen = power_seen or power.on is True
        sides.update(k for k, b in (("clear", left), ("barrage", right)) if b.on)
        charges.add(f.S.stacks)
    check(sides == {"clear", "barrage"}, "the demo shows both procs, each on its side")
    check(charges == {0, 1, 2, 3, 4}, "the charges building up")
    check(pom_seen and eur_seen and power_seen, "Presence of Mind, Eureka and Arcane Power")
    heard = f.sound_files()[demo_sounds:]
    check("clear.ogg" in heard and "barrage.ogg" in heard, "the demo plays the sound of each proc")
    f.slash("demo")
    f.M.advance(0.5)
    check(not any(b.on for b in hud.procs.values()) and f.S.stacks == 0 and not any(c._shown for c in hud.crystals.values()),
          "end of the demo: everything goes out")
    before = len(f.sound_files())
    f.run('Mock.ns.Set("sound", false)')
    said = f.slash("sons")
    check(f.sound_files()[before:] == ["clear.ogg", "barrage.ogg"], "/arc sons (French alias of sounds) plays both sounds, even with sounds off")
    check(said == ["Idées claires : son du jeu 4874.", "Barrage de projectiles : son du jeu 3333."],
          "and says, in French, which sound each proc plays")
    check(f.M.lastKit == 3333, "no file and no choice: Missile Barrage plays the Arcane Missiles sound")
    f.run('Mock.ns.Hud.PreviewSound("clear")')
    check(f.M.lastKit == 4874, "and Clearcasting plays the sound of the Clearcasting spell")
    f.slash("son 4874")
    check(f.M.lastKit == 4874 and f.ns.db.soundKit.barrage is None, "/arc son 4874: plays a game sound, without changing anything")
    f.slash("son barrage 3071")
    check(f.ns.db.soundKit.barrage == 3071 and f.M.lastKit == 3071, "/arc son barrage 3071: that game sound is picked for Missile Barrage")
    before = len(f.sound_files())
    f.slash("sons")
    check(f.sound_files()[before:] == ["clear.ogg"] and f.M.lastKit == 3071, "Missile Barrage then plays the picked sound, without looking for a file")
    f.slash("son clear 999999")
    check(f.ns.db.soundKit.clear is None, "id unknown to the game: the choice is not kept")
    f.slash("son barrage")
    check(f.ns.db.soundKit.barrage is None, "/arc son barrage: back to the default sound")
    f.slash("son burst 3071")
    check(f.ns.db.soundKit.burst is None, "/arc son burst: that cue no longer exists")
    f.run('Mock.ns.Hud.Preview("clear"); Mock.ns.Hud.Preview("barrage")')
    f.M.advance(0.6)
    check(left.on is True and right.on is True and hud.fight._alpha > 0.9 and left.arc.time._text == "8",
          "preview: both procs show out of combat, with a made-up time left")
    f.M.advance(0.3)
    check(left.arc.echo._alpha == 0, "the preview's wave is over: only the arc is left")
    f.run('Mock.ns.Hud.Preview("clear")')
    f.M.advance(0.2)
    check(0 < left.arc.echo._alpha < 0.8, "a new preview starts the wave again, even with the proc already shown")
    f.run('Mock.ns.SetZone("clear", "wave", false)')
    check(left.arc.echo._alpha == 0 and left.arc._shown is True, "turning the wave off during the preview stops it, the arc stays")
    pv = Game(pre="Mock.spells[11366].known = true")
    pv.run('Mock.ns.Hud.Preview("clear"); Mock.ns.Hud.Preview("barrage"); Mock.ns.Hud.Preview("heat")')
    pv.M.advance(1.0)
    parts = list(pv.ns.Hud.procs.values()) + [pv.ns.Hud.heatArc]
    lit = [f._shown is True for f in parts]
    pv.fight()
    pv.M.advance(0.5)
    check(all(lit) and not any(f._shown for f in parts), "a fight starts during a preview: the made-up procs go away")
    no_errors(pv, "preview cut by a fight")
    f.run('Mock.ns.SetZone("clear", "wave", true)')
    f.M.advance(5.5)
    check(left.on is False and right.on is False, "then they go away after a few seconds")
    f.slash("verrou")
    check(f.ns.db.locked is False, "/arc verrou (French alias of lock): the HUD unlocks to be moved")
    f.slash("verrou")
    no_errors(f, "around the character")

    print("Saved variables from earlier versions")
    m = Game(pre='ArcanumDB = { version = 4, point = { "CENTER", "CENTER", 0, -170 }, showNext = false, '
                 'showMana = true, scale = 1.2, targetStacks = 3, decor = "fleurs" }')
    check(m.ns.db.zones.clear.form == "arc" and m.ns.db.decor is None, "an old decoration name in the saved settings: the procs are arcs")
    m2 = Game(pre='ArcanumDB = { version = 5, decor = "aucun" }')
    check(m2.ns.db.zones.clear.form == "icon", "the old choice \"aucun\" (none): no arc, the procs stay icons")
    check(m.ns.db.point[3] == 0 and m.ns.db.point[4] == 0 and m.ns.db.spread == 150,
          "upgrade from a 0.12: the HUD is centred on the character again")
    check(m.ns.db.showNext is None and m.ns.db.showMana is None and m.ns.db.targetStacks is None and m.ns.db.scale == 1.2,
          "the settings of the old ring and of the advice are forgotten, the others kept")
    old = Game(pre='ArcanumDB = { version = 2, wrathStacks = 3, thrifty = true }')
    check(old.ns.db.wrathStacks is None and old.ns.db.thrifty is None and old.ns.db.targetStacks is None
          and old.ns.db.version == 10, "settings from a 0.x: the advice thresholds are dropped, nothing takes their place")
    m3 = Game(pre='ArcanumDB = { version = 5, soundKit = { barrage = "voix" }, targetStacks = 3, burstOne = true, '
                  'fillerRank = "max", cutForClear = true, openWrath = true, adviseBurst = false, anticipate = true, '
                  'learn = { cd = { power = 180 } } }')
    db = m3.ns.db
    check(db.soundKit.barrage == "voice" and m3.run('return Mock.ns.Hud.SoundName("barrage")') == "Voix du jeu",
          "upgrade to 2.0: the saved sound choice \"voix\" becomes \"voice\"")
    check(all(db[key] is None for key in ("targetStacks", "burstOne", "fillerRank", "cutForClear", "openWrath",
                                          "adviseBurst", "anticipate")),
          "upgrade to 2.0: the settings of the advice engine are deleted")
    check(db.learn.cd is None, "upgrade to 2.0: the learned cooldowns are deleted")
    check(db.version == 10, "upgrade to 2.0: the saved variables are at the current version (10)")
    for game in (m, m2, old, m3):
        game.M.advance(1.0)
    no_errors(m, "settings upgrade from 0.12")
    no_errors(m3, "settings upgrade to 2.0")

    print("Sounds by their name")
    q = Game()
    name = lambda key: q.run('return Mock.ns.Hud.SoundName("%s")' % key)
    check(name("barrage") == "Par défaut", "settings: the Missile Barrage sound is the default one")
    q.run('Mock.lastKit = nil; Mock.ns.Hud.CycleSound("barrage", 1)')
    check(q.ns.db.soundKit.barrage == "none" and name("barrage") == "Aucun son" and q.M.lastKit is None,
          "next arrow: no sound for this proc")
    q.fight()
    q.M.proc("Barrage de projectiles", 400588)
    q.M.advance(0.5)
    check(q.S.barrage.active and q.M.lastKit is None and len(q.sound_files()) == 0, "it then fires in silence")
    q.cast(AM, 1.0)
    q.M.proc("Idées claires", 12536)
    q.M.advance(0.5)
    check(q.S.clear.active and q.M.lastKit == 4874, "and Clearcasting keeps its sound")
    q.M.setCombat(False)
    q.run('Mock.ns.Hud.CycleSound("barrage", 1)')
    check(q.ns.db.soundKit.barrage == 18019 and q.M.lastKit == 18019 and name("barrage") == "Notification Battle.net",
          "next arrow: the first named sound is picked and played")
    for _ in range(3):
        q.run('Mock.ns.Hud.CycleSound("barrage", -1)')
    check(q.ns.db.soundKit.barrage == "voice" and name("barrage") == "Voix du jeu" and q.spoken()[-1] == "Barrage de projectiles",
          "previous arrow from the default: the game voice says the proc's name, in French")
    q.run('Mock.voices = {}; Mock.ns.Hud.CycleSound("barrage", 1)')
    check(q.ns.db.soundKit.barrage is None, "next arrow from the voice: back to the default sound")
    q.run('Mock.ns.Hud.CycleSound("barrage", -1)')
    check(q.ns.db.soundKit.barrage == 3074, "client without a text-to-speech voice: the voice is not offered")
    said = q.slash("son clear voix")
    check(q.ns.db.soundKit.clear is None and said == ["ce client n'a aucune voix de synthèse installée : choix inchangé."],
          "/arc son clear voix without a voice installed: nothing changed")
    q.run('Mock.voices = { { voiceID = 7 } }')
    said = q.slash("son clear voix")
    check(q.ns.db.soundKit.clear == "voice" and q.spoken()[-1] == "Idées claires" and said == ["Idées claires : voix du jeu."],
          "/arc son clear voix (French alias of voice): the voice says \"Idées claires\"")
    q.slash("son barrage 1234")
    check(name("barrage") == "Son n° 1234", "a number outside the list shows as is")
    q.run('Mock.ns.Hud.CycleSound("barrage", 1)')
    check(q.ns.db.soundKit.barrage is None, "and stays one of the choices: the next arrow goes back to the default")
    said = q.slash("son barrage aucun")
    check(q.ns.db.soundKit.barrage == "none" and said == ["Barrage de projectiles : aucun son."], "/arc son barrage aucun: no sound")
    no_errors(q, "sounds by their name")

    print("Frugality: game calls and display operations")
    def cost(setup, seconds=10.0):
        q = Game()
        q.buffed()
        setup(q)
        q.M.advance(1.0)
        q.M.resetCalls()
        q.M.ops = 0
        q.M.advance(seconds)
        return q.M.totalCalls() / seconds, q.M.ops / (seconds / 0.05), q

    def in_combat(q):
        q.fight()
        q.cast(AB)
        q.cast(AB)

    calls, ops, q = cost(in_combat)
    print("        in combat: %.0f game calls per second, %.1f display operations per frame" % (calls, ops))
    check(calls < 80, "in combat: fewer than 80 game calls per second")
    check((q.M.calls["C_UnitAuras.GetPlayerAuraBySpellID"] or 0) == 0 and (q.M.calls["C_UnitAuras.GetAuraDataBySpellName"] or 0) == 0,
          "in combat: no aura asked from the game (it hides them)")
    check(ops < 45, "in combat: fewer than 45 display operations per frame")
    calls, ops, q = cost(lambda q: None)
    print("        HUD hidden: %.0f game calls per second, %.1f display operations per frame" % (calls, ops))
    check(calls < 25, "HUD hidden: fewer than 25 game calls per second")
    check(ops < 2, "HUD hidden: almost no display operation")
    leaks = sorted(set(q.M.leaks.values()))
    check(len(leaks) == 0, "no unexpected global variable%s" % (leaks and ": %s" % ", ".join(leaks) or ""))

    print("Leaving combat: back to the truth")
    g.M.advance(3.0)
    g.M.expire()
    g.M.advance(0.3)
    check(g.S.stacks == 0, "window over")
    g.cast(AB)
    g.cast(AB)
    g.M.setCombat(False)
    g.M.advance(0.3)
    check(g.S.stacks == 2 and g.S.stacksSource == "aura", "charges read from the aura again")

    print("Button glow (client where the cost does not follow the procs)")
    h = Game(pre="Mock.costAware = false")
    h.fight()
    h.cast(AB)
    h.cast(AB)
    check(h.S.stacks == 2, "charges tracked without the help of the cost")
    h.M.advance(1.5)
    check(h.S.stacks == 2, "the cost, unchanged, does not reset the charges")
    h.run('Mock.overlays[25345] = true; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 25345)')
    h.M.advance(0.2)
    check(h.S.barrage.active and h.S.barrage.source == "glow", "Missile Barrage detected by the button glow")
    h.run('Mock.overlays[25345] = nil; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 25345)')
    h.M.advance(0.2)
    check(not h.S.barrage.active, "glow over: Missile Barrage removed")
    h.M.advance(15)
    check(h.S.stacks == 2, "15 s later: still 2 charges")
    h.M.advance(3)
    check(h.S.stacks == 0, "without any other signal, the charges drop at the end of the 18 s window")
    no_errors(h, "button glow")

    print("Blizzard's Cooldown Manager (tracked buffs)")
    c = Game(pre='Mock.costAware = false; Mock.trackBuff(41, 400588, "Barrage de projectiles"); '
                 'Mock.trackBuff(42, 11213, "Idées claires")')
    c.fight()
    c.M.advance(1.0)
    check(not c.S.barrage.active and not c.S.clear.active, "icons off: no proc")
    c.M.proc("Barrage de projectiles", 400589)
    c.M.advance(0.2)
    check(c.S.barrage.active and c.S.barrage.source == "manager", "Missile Barrage read from the Cooldown Manager icon")
    c.M.proc("Idées claires", 12536)
    c.M.advance(0.4)
    check(c.S.clear.active and c.S.clear.source == "manager", "Clearcasting read from the icon (talent 11213)")
    c.cast(AM)
    c.M.advance(0.7)
    check(not c.S.barrage.active, "icon off for half a second: Missile Barrage removed")
    c.slash("diag")
    check("barrage=éteint" in c.M.named["ArcanumDiag"].text, "the diagnostics show the Cooldown Manager icons")
    no_errors(c, "Cooldown Manager")

    print("Aura readable in combat (spell flagged \"never secret\")")
    k = Game(pre='Mock.neverSecret["Déflagration des Arcanes"] = true')
    k.fight()
    k.cast(AB)
    k.cast(AB)
    check(k.S.stacks == 2 and k.S.stacksSource == "aura", "charges read from the aura even in combat")
    k.cast(FIREBALL)
    check(k.S.stacks == 2, "Fireball: the aura keeps its 2 charges")
    k.run('Mock.auras["Déflagration des Arcanes"] = nil; Mock.fire("UNIT_AURA", "player", {})')
    k.M.advance(0.3)
    check(k.S.stacks == 0, "aura gone and known to be readable: 0 charge")
    no_errors(k, "readable aura")

    print("Cost missing when the spell is free (GetSpellPowerCost returns nil)")
    n = Game(pre="Mock.freeMeansNil = true")
    n.fight()
    n.cast(AB)
    n.M.proc("Barrage de projectiles", 400588)
    n.M.advance(0.3)
    check(n.S.barrage.active, "Missile Barrage detected when the game no longer announces a cost")
    no_errors(n, "nil cost")

    print("First Arcane Blast cast right before combat")
    r = Game()
    r.M.target = True
    r.run('Mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", 400574)')   # the spell goes off…
    r.M.setCombat(True)                                                            # …combat starts
    r.run(BLAST_AURA % 1)
    r.M.advance(0.3)
    check(r.S.stacks == 1, "the charge is not lost")
    no_errors(r, "start of combat")

    print("Display, settings, demo")
    d = Game()
    d.slash("")
    check(d.M.named["ArcanumOptions"]._shown is True, "/arc opens the settings")
    said = d.slash("demo")
    check(d.S.demo is True and said == ["démonstration lancée (/arc demo pour l'arrêter)."], "/arc demo starts the demo")
    seen = set()
    for _ in range(240):
        d.M.advance(0.05)
        seen.add(d.S.stacks)
    check(seen == {0, 1, 2, 3, 4}, "the demo plays the whole cycle (0 to 4 charges)")
    d.slash("demo")
    d.M.advance(0.5)
    check(d.S.demo is False and d.S.stacks == 0, "demo stopped: state back to zero")
    d.slash("scale 130")
    hud = d.M.named["ArcanumHUD"]
    check(abs(d.ns.db.scale - 1.3) < 1e-6 and abs(hud._scale - 1.3) < 1e-6, "/arc scale 130")
    said = d.slash("lock")
    check(d.ns.db.locked is False and hud._mouse is True and said == ["HUD déverrouillé : fais-le glisser, puis /arc verrou."],
          "/arc lock unlocks the HUD")
    d.M.advance(0.5)
    group = d.ns.Hud.fight
    check(group._alpha > 0.9, "HUD unlocked: visible")
    said = d.slash("lock")
    d.M.advance(1.0)
    check(group._alpha < 0.05 and said == ["HUD verrouillé."], "HUD locked, out of combat, without a target: hidden")
    d.M.target = True
    d.run('Mock.fire("PLAYER_TARGET_CHANGED")')
    d.M.advance(1.0)
    check(group._alpha > 0.9, "hostile target: HUD visible")
    for zone, key in (("charges", "show"), ("clear", "show"), ("remind", "armor"), ("remind", "armor"), ("buffs", "pom")):
        d.run('Mock.ns.SetZone("%s", "%s", not Mock.ns.db.zones.%s.%s)' % (zone, key, zone, key))
        d.M.advance(0.2)
    d.slash("diag")
    report = d.M.named["ArcanumDiag"].text
    check("Déflagration des Arcanes" in report and "JOURNAL" in report, "/arc diag builds the report")
    d.fight()
    d.cast(AB)
    d.slash("diag")
    report = d.M.named["ArcanumDiag"].text
    check("charges 0 -> 1 (casts)" in report, "the diagnostics log keeps the state changes")
    said = d.slash("macro")
    check(len(d.M.macros) == 0 and said == ["les macros ne se modifient pas en combat. Réessaie hors combat."],
          "/arc macro refused in combat")
    d.M.setCombat(False)
    d.slash("macro")
    body = d.M.macros[1].body
    check(body == "#showtooltip Courroux des Arcanes\n/cast Eurêka !\n/stopcasting\n/cast Présence spirituelle\n/stopcasting\n/cast Courroux des Arcanes",
          "/arc macro: Eureka, Presence of Mind, Arcane Wrath, separated by /stopcasting, with the game's names")
    d.run('Mock.spells[12043].known = false; Mock.fire("SPELLS_CHANGED")')
    d.slash("macro")
    check(len(d.M.macros) == 1 and "Présence" not in d.M.macros[1].body, "run again: the macro is updated, not duplicated")
    d.slash("reset")
    check(d.ns.db.scale == 1 and d.ns.db.locked is True, "/arc reset restores the settings")
    help_fr = d.slash("aide")
    check(len(help_fr) == 12 and help_fr[0] == "/arc : ouvrir les réglages" and "/arc verrou : déplacer ou fixer le HUD" in help_fr
          and "/arc taille 120 : taille du HUD en pourcentage" in help_fr, "an unknown word prints the help, in French")
    check(d.slash("conseil") == help_fr and d.slash("aoe") == help_fr and d.S.aoe is None,
          "the removed commands (conseil, aoe) only print the help")
    no_errors(d, "display")

    print("Regressions found by the code review")
    r = Game()
    r.buffed()
    r.M.advance(1.2)
    hud = r.ns.Hud
    left, right = r.run("return Mock.ns.Hud.procs[1]"), r.run("return Mock.ns.Hud.procs[2]")
    stuck = 0
    for phase in range(10):   # the preview can end at any moment between two state passes
        r.M.advance(0.1 * phase + 0.03)
        r.run('Mock.ns.Hud.Preview("clear"); Mock.ns.Hud.Preview("barrage"); Mock.ns.Hud.Preview("heat")')
        r.M.advance(7)
        stuck += sum(1 for f in (left, right, hud.heatArc) if f.on or f.vis != 0 or f._shown)
        stuck += sum(1 for a in (left.arc, right.arc, hud.heatArc) if a.echo._alpha != 0)
    check(stuck == 0, "after a preview the procs are fully hidden, whenever it ends (no flash at the next fight)")
    r.fight()
    r.cast(POM)
    r.M.advance(0.5)
    pom = hud.pomIcon
    r.run('Mock.ns.Set("enabled", false)')
    r.M.advance(1.5)
    r.cast(WRATH)             # Presence of Mind ends while the HUD is switched off
    r.M.advance(1.5)
    r.run('Mock.ns.Set("enabled", true)')
    r.M.advance(0.05)
    check(pom.on is False and pom.vis == 0 and pom._alpha == 0,
          "a buff that ended while the HUD was switched off does not flash when it is switched back on")

    r.run('Mock.ns.Set("enabled", false); Mock.lastKit = nil')
    before = len(r.sound_files())
    r.M.proc("Barrage de projectiles", 400588)
    r.M.advance(0.6)
    check(r.S.barrage.active and len(r.sound_files()) == before and r.M.lastKit is None,
          "HUD switched off: a proc plays no sound")
    r.run('Mock.ns.Set("enabled", true)')
    r.cast(AM)
    r.M.setCombat(False)
    r.M.advance(1.5)

    before = len(r.sound_files())
    r.M.proc("Idées claires", 12536)
    r.M.advance(0.5)
    check(r.S.clear.active and len(r.sound_files()) == before + 1, "a proc is announced once when it fires")
    r.slash("demo")
    r.M.advance(1)
    r.slash("demo")
    r.M.advance(1.5)
    check(r.S.clear.active and len(r.sound_files()) == before + 1,
          "found again after the demo stops: the same proc is not announced a second time")
    r.run('Mock.fire("PLAYER_ENTERING_WORLD", false, true)')
    r.M.advance(1.5)
    check(r.S.clear.active and len(r.sound_files()) == before + 1, "nor after a loading screen")
    no_errors(r, "review: display and sounds")

    d = Game()                # Arcane Intellect and armor missing: two reminders on screen
    d.M.advance(1.2)
    check(len(list(d.S.reminders.values())) == 2 and d.ns.Hud.prep._alpha > 0.9, "two reminders before the demo")
    d.slash("demo")
    d.M.advance(2.5)
    check(len(list(d.S.reminders.values())) == 0 and d.ns.Hud.prep._alpha == 0, "the demo clears the reminders from the screen")
    d.slash("demo")
    d.M.advance(2.5)
    check(len(list(d.S.reminders.values())) == 2, "they come back when it stops")
    no_errors(d, "review: demo")

    k = Game(pre="Mock.costAware = false")   # a client where only the button glow shows Missile Barrage
    k.fight()
    k.run('Mock.overlays[25345] = true; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 25345)')
    k.M.advance(0.3)
    before = len(k.sound_files())
    check(k.S.barrage.active and k.S.barrage.source == "glow", "Missile Barrage seen by the button glow")
    k.cast(AM, 0.3)           # the cast spends it; the game has not sent the end of the glow yet
    check(not k.S.barrage.active and len(k.sound_files()) == before,
          "glow still lit right after Arcane Missiles: the proc just spent is not announced again")
    k.run('Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 25345)')
    k.M.advance(1.5)
    check(not k.S.barrage.active and len(k.sound_files()) == before, "and stays off once the glow ends")
    no_errors(k, "review: late glow")

    z = Game()
    frame = z.M.named["ArcanumHUD"]
    z.run('Mock.ns.db.point = { "CENTER", "CENTER", 100, -50 }; Mock.ns.Set("scale", 2)')
    check(frame._scale == 2 and frame._points[1][4] == 50 and frame._points[1][5] == -25,
          "the position is kept in screen units: doubling the size halves the anchor offsets, the HUD does not move")
    z.run('Mock.ns.Set("scale", 1)')
    check(frame._points[1][4] == 100 and frame._points[1][5] == -50, "back to normal size: same place")
    old = Game(pre='ArcanumDB = { version = 5, scale = 2, point = { "CENTER", "CENTER", 40, 10 }, showIdle = true, '
                   'idleAlpha = 0.5, learn = { checks = { burstGap = 0.2, pomChannel = "conservée", mana = "secret" } } }')
    check(old.ns.db.point[3] == 80 and old.ns.db.point[4] == 20,
          "a position saved by 1.x (in the HUD's scaled units) is converted, so the HUD stays where it was")
    check(old.ns.db.showIdle is None and old.ns.db.idleAlpha is None and old.ns.db.learn.checks.burstGap is None
          and old.ns.db.learn.checks.pomChannel is None and old.ns.db.learn.checks.mana == "secret",
          "the setting that showed nothing and the old burst observations are dropped; the rest is kept")
    no_errors(old, "review: saved position")

    print("The rune arc is the timer")
    ar = Game()
    ar.buffed()
    ar.fight()
    side = lambda key: ar.run("for _, b in ipairs(Mock.ns.Hud.procs) do if b.def.key == '%s' then return b end end" % key)
    mb, cc = side("barrage"), side("clear")
    ar.M.proc("Barrage de projectiles", 400588)
    ar.M.advance(1.0)
    full = mb.arc.lit._h
    ar.M.advance(6.5)
    half = mb.arc.lit._h
    check(full > 235 and abs(half - 128) < 8 and mb.arc.unlit._h == 256 and mb.arc.lit._points[1][1] == "BOTTOM",
          "it empties from top to bottom: half of it is left halfway (%d of 256 px)" % half)
    check(mb.arc.last is False and mb.arc.time._text == "7" and mb.arc.time._size == 24, "with the seconds left inside its curve")
    ar.M.advance(4.0)
    check(mb.arc.time._text == "3" and mb.arc.last is True and mb.arc.time._size == 34 and mb.arc.lit._desat is True
          and list(mb.arc.unlit._color.values())[:3] == [1, 1, 1], "the last 3 seconds: the whole arc turns white and the number grows")
    ar.cast(AM, 1.0)
    ar.M.proc("Barrage de projectiles", 400588)
    ar.M.advance(0.5)
    check(mb.arc.last is False and mb.arc.time._size == 24 and not mb.arc.lit._desat, "a new proc: whole again, in its own colors")
    ar.M.proc("Barrage de projectiles", 400588, 60)          # refreshed by the game: nothing announces it in combat
    ar.M.advance(17.0)
    check(ar.S.barrage.active and ar.S.barrage.expire is None and mb.arc.time._text == "" and mb.arc.lit._h == 256,
          "time left unknown: the arc stays whole, without a number")
    ar.run('Mock.ns.SetZone("barrage", "form", "both")')
    ar.M.advance(0.2)
    check(mb.arc._shown is True and mb.round._shown is True and mb.arc._points[1][4] == 48 and mb.arc.time._text == "",
          "form \"both\": the icon, its arc on the outer side, and the seconds only on the icon")
    ar.run('Mock.ns.SetZone("barrage", "form", "icon")')
    check(mb.arc._shown is False and mb.round._shown is True and cc.arc._shown is True, "form \"icon\", for this proc only")
    no_errors(ar, "arc timer")

    print("Settings zone by zone")
    zo = Game(pre="Mock.spells[11366].known = true")
    zo.buffed()
    zo.fight()
    for _ in range(4):
        zo.cast(AB)
    hud = zo.ns.Hud
    crystal, bar = hud.crystals[1], hud.bar
    spot = lambda f: (f._points[1][4] * f._scale, f._points[1][5] * f._scale)   # on screen, from the character
    before, bar_before = spot(crystal), spot(bar)
    zo.run('Mock.ns.SetZone("charges", "size", 1.5)')
    after = spot(crystal)
    check(crystal._scale == 1.5 and abs(after[0] - before[0] * 1.5) < 0.01 and abs(after[1] - before[1]) < 0.01
          and spot(bar)[1] < bar_before[1], "charges at 150 %: larger, still centred at the same height, their bar lower")
    check(all(f._scale == 1 for f in hud.procs.values()) and hud.heatArc._scale == 1, "the other zones keep their size")
    zo.run('Mock.ns.SetZone("charges", "bar", false)')
    zo.M.advance(0.2)
    check(bar._alpha == 0 and hud.barText._text == "" and crystal._shown is True, "the bar can be hidden, the crystals stay")
    zo.cast(POM, 0.5)
    check(hud.pomIcon.on is True, "Presence of Mind shows")
    zo.run('Mock.ns.SetZone("buffs", "pom", false)')
    zo.cast(AP, 0.6)
    check(hud.pomIcon.on is False and hud.powerIcon.on is True and hud.powerIcon._points[1][4] == 0,
          "a buff turned off on its own: the others stay, centred")
    zo.run('Mock.ns.SetZone("buffs", "pom", true)')
    zo.M.advance(0.5)
    check(hud.pomIcon.on is True and hud.pomIcon._shown is True and hud.pomIcon._alpha > 0.9, "turned back on: it is back")
    no_errors(zo, "zones")

    rm = Game(pre="Mock.items = {}; Mock.spells[11366].known = true")
    rm.M.advance(1.5)
    reminders = lambda: sorted(rm.S.reminders.values())
    check(reminders() == ["food", "gemspell", "intellect", "magearmor", "water"], "five reminders")
    for key, gone in (("food", "food"), ("gem", "gemspell"), ("armor", "magearmor")):
        rm.run('Mock.ns.SetZone("remind", "%s", false)' % key)
        rm.M.advance(0.1)
        check(gone not in reminders(), "reminder \"%s\" turned off on its own: gone right away" % key)
    check(reminders() == ["intellect", "water"], "the others stay")
    rm.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 1, duration = 20, expirationTime = Mock.now + 20 }; '
           'Mock.fire("UNIT_AURA", "player", {})')
    rm.M.advance(1.0)
    hidden = rm.ns.Hud.prep._alpha
    rm.run('Mock.ns.SetZone("heat", "show", false)')
    rm.M.advance(1.0)
    check(hidden == 0 and rm.ns.Hud.prep._alpha > 0.9, "Heating Up takes the place of the reminders, except when it is turned off")
    no_errors(rm, "reminders one by one")

    up = Game(pre='ArcanumDB = { version = 9, decor = true, flash = false, showCharges = false, showHeat = true, showProcs = true, '
                  'showReminders = false, soundKit = { heat = 1507 }, spread = 170 }')
    z = up.ns.db.zones
    check(z.clear.form == "arc" and z.clear.wave is False and z.clear.show is True and z.charges.show is False and z.heat.show is True
          and not any(z.remind[k] for k in ("intellect", "armor", "water", "food", "gem")) and z.remind.size == 1,
          "upgrade from 2.4: what was hidden stays hidden, zone by zone")
    check(up.ns.db.version == 10 and up.ns.db.spread == 170 and up.ns.db.soundKit.heat == 1507
          and all(up.ns.db[k] is None for k in ("decor", "flash", "showCharges", "showHeat", "showProcs", "showReminders")),
          "the old settings are gone, the others kept")
    noproc = Game(pre="ArcanumDB = { version = 9, showProcs = false, decor = false }").ns.db.zones
    check(not (noproc.clear.show or noproc.barrage.show or noproc.buffs.pom or noproc.buffs.eureka or noproc.buffs.power)
          and noproc.barrage.form == "icon" and noproc.heat.form == "icon", "procs hidden, and arcs hidden, in 2.4: the same in 2.5")
    odd = Game(pre='ArcanumDB = { version = 10, zones = { clear = { form = "ring", size = 9 }, heat = 3 } }')
    z = odd.ns.db.zones
    check(z.clear.form == "arc" and z.clear.size == 1 and z.clear.show is True and z.heat.form == "arc" and z.buffs.pom is True,
          "unreadable zone settings go back to their default")
    odd.slash("reset")
    odd.run('Mock.ns.SetZone("clear", "size", 1.4)')
    check(odd.ns.DEFAULTS.zones.clear.size == 1, "changing a zone never changes the defaults")
    no_errors(up, "upgrade to 2.5")
    no_errors(odd, "unreadable zone settings")

    print("The settings window: a picture of the HUD")
    w = Game(pre="Mock.spells[11366].known = true")
    w.slash("")
    ed = w.M.named["ArcanumOptions"].editor
    click = lambda f: f._scripts.OnClick(f)
    keys = ("all", "clear", "barrage", "buffs", "charges", "heat", "remind")
    check(ed.selected == "all" and sorted(ed.buttons.keys()) == sorted(keys), "it opens on the whole HUD; six zones and the character can be clicked")
    for key in keys:
        click(ed.buttons[key])
        check(ed.selected == key and [k for k in ed.pages.keys() if ed.pages[k]._shown] == [key]
              and [k for k in keys if ed.buttons[k].selected] == [key], "click on \"%s\": its settings, and only them" % key)
    def widgets(page):
        """The clickable pieces of a page, by the text they show."""
        return dict((f.label._text, f) for f in page.clickable.values() if f.label is not None)
    w.run("""
      for key, page in pairs(Mock.named.ArcanumOptions.editor.pages) do
        page.clickable = {}
        for f in pairs(Mock.frames) do if f._parent == page and f._scripts.OnClick then page.clickable[#page.clickable + 1] = f end end
      end""")
    w.run("""
      local hud = { [Mock.ns.Hud.heatArc] = true }
      for _, f in ipairs(Mock.ns.Hud.procs) do hud[f.arc] = true end
      function Mock.waves()   -- the arcs of the picture (not those of the HUD) with their wave showing
        local n = 0
        for f in pairs(Mock.frames) do if f.echo and not hud[f] and (f.echo._alpha or 0) > 0 then n = n + 1 end end
        return n
      end""")
    w.M.advance(0.7)
    check(w.M.waves() == 0, "nothing moves on the picture until a proc is changed")
    w.run('Mock.ns.SetZone("barrage", "wave", false)')
    w.M.advance(0.1)
    off = w.M.waves()
    w.run('Mock.ns.SetZone("barrage", "wave", true)')
    w.M.advance(0.1)
    check(off == 0 and w.M.waves() == 1, "\"light wave\" turned on: it plays on the picture, since the window covers the HUD")
    clear = widgets(ed.pages.clear)
    click(ed.buttons.clear)
    click(clear["Icône"])
    check(w.ns.db.zones.clear.form == "icon" and w.ns.db.zones.barrage.form == "arc", "\"Icône\" on the Clearcasting page: that proc only")
    click(clear["+"])
    check(abs(w.ns.db.zones.clear.size - 1.1) < 1e-6 and w.ns.db.scale == 1, "\"+\": that zone grows, not the HUD")
    click(clear[">"])
    check(w.ns.db.soundKit.clear == "none" and clear["Par défaut"].label._text == "Aucun son", "\">\": the next sound, for that proc only")
    click(ed.buttons.all)
    for f in ed.pages.all.clickable.values():
        if f.label is not None and f.label._text == "+":
            click(f)
    check(abs(w.ns.db.scale - 1.05) < 1e-6 and w.ns.db.spread == 160, "on the character's page, \"+\": the size of the whole HUD, and the spread")
    rows = [f for f in ed.pages.remind.clickable.values() if f.label is None]
    for f in rows:
        click(f)
    check(len(rows) == 5 and not any(w.ns.db.zones.remind[k] for k in ("intellect", "armor", "water", "food", "gem")),
          "the reminders page has five switches, one per reminder")
    w.slash("reset")
    check(w.ns.db.zones.clear.form == "arc" and clear["+"] is not None, "/arc reset puts the zones back to their default")
    no_errors(w, "settings window")

    print("The game's Options > AddOns list")
    o = Game()
    cats = list(o.M.settingsCategories.values())
    check(len(cats) == 1 and cats[0].name == "Arcanum" and o.M.named["ArcanumOptionsPanel"] is not None,
          "Arcanum registers one panel in the game's AddOns list")
    o.run('Mock.ns.Options.Refresh()')
    o.slash("")
    window = o.M.named["ArcanumOptions"]
    check(window._shown is True, "/arc still opens Arcanum's own window")
    panel = o.M.named["ArcanumOptionsPanel"]
    check(panel.editor is None, "its settings are only built when it is opened")
    panel._scripts.OnShow(panel)
    o.run('Mock.ns.SetZone("charges", "show", false)')
    check(panel.editor is not None and o.ns.db.zones.charges.show is False, "a change refreshes both copies of the settings without error")
    o.fight()
    o.M.advance(0.3)
    no_errors(o, "game options panel")
    bare = Game(pre="Settings = nil")
    check(len(list(bare.M.settingsCategories.values())) == 0 and bare.ns.Options.category is None,
          "a client without that list gets no panel")
    bare.slash("")
    check(bare.M.named["ArcanumOptions"]._shown is True, "and /arc works there all the same")
    no_errors(bare, "client without the game's options list")

    print("English client")
    e = Game(pre='Mock.locale = "enUS"')
    check(e.run("return next(Mock.ns.L)") is None, "no translation is loaded: the strings stay in English")
    e.slash("")
    check(e.M.named["ArcanumOptions"]._shown is True, "/arc opens the settings window")
    name = lambda key: e.run('return Mock.ns.Hud.SoundName("%s")' % key)
    check(name("barrage") == "Default", "the Missile Barrage sound is named \"Default\"")
    e.run('Mock.ns.Hud.CycleSound("barrage", 1)')
    check(name("barrage") == "No sound", "next arrow: \"No sound\"")
    e.run('Mock.ns.Hud.CycleSound("barrage", 1)')
    check(e.ns.db.soundKit.barrage == 18019 and name("barrage") == "Battle.net notification",
          "next arrow: \"Battle.net notification\"")
    help_en = e.slash("help")
    commands = ("/arc: ", "/arc demo: ", "/arc lock: ", "/arc scale 120: ", "/arc spread 150: ", "/arc decor: ", "/arc sounds: ",
                "/arc sound 3071: ", "/arc sound barrage voice: ", "/arc macro: ", "/arc diag: ", "/arc reset: ")
    check([line[:len(start)] for line, start in zip(help_en, commands)] == list(commands) and len(help_en) == len(commands),
          "the help lists the English commands")
    check(not any(word in line for line in help_en for word in ("verrou", "taille", "ecart", "sons", "voix", " : ")),
          "and none of their French aliases")
    hud = e.M.named["ArcanumHUD"]
    said = e.slash("lock")
    check(e.ns.db.locked is False and hud._mouse is True and said == ["HUD unlocked: drag it, then /arc lock."],
          "/arc lock unlocks the HUD")
    said = e.slash("lock")
    check(e.ns.db.locked is True and hud._mouse is False and said == ["HUD locked."], "/arc lock again locks it")
    e.slash("scale 130")
    check(abs(e.ns.db.scale - 1.3) < 1e-6 and abs(hud._scale - 1.3) < 1e-6, "/arc scale 130")
    e.slash("spread 120")
    left = e.run("for _, b in ipairs(Mock.ns.Hud.procs) do if b.def.key == 'clear' then return b end end")
    check(e.ns.db.spread == 120 and left._points[1][4] == -120, "/arc spread 120")
    said = e.slash("sound barrage")
    check(e.ns.db.soundKit.barrage is None and said == ["Missile Barrage: default sound."], "/arc sound barrage: back to the default sound")
    before = len(e.sound_files())
    said = e.slash("sounds")
    check(e.sound_files()[before:] == ["clear.ogg", "barrage.ogg"]
          and said == ["Clearcasting: game sound 4874.", "Missile Barrage: game sound 3333."],
          "/arc sounds plays both sounds and names them in English")
    said = e.slash("sound barrage 3071")
    check(e.ns.db.soundKit.barrage == 3071 and e.M.lastKit == 3071 and said == ["Missile Barrage: game sound 3071."],
          "/arc sound barrage 3071 picks that game sound")
    said = e.slash("sound barrage voice")
    check(e.ns.db.soundKit.barrage == "voice" and e.spoken()[-1] == "Missile Barrage" and name("barrage") == "Game voice"
          and said == ["Missile Barrage: game voice."], "/arc sound barrage voice: the game voice says \"Missile Barrage\"")
    e.slash("diag")
    report = e.M.named["ArcanumDiag"].text
    check("Arcanum" in report and "LOG" in report and "JOURNAL" not in report, "/arc diag builds the report, in English")
    e.slash("verrou")
    check(e.ns.db.locked is False, "French alias on an English client: /arc verrou")
    e.slash("verrou")
    e.slash("taille 120")
    check(abs(e.ns.db.scale - 1.2) < 1e-6 and abs(hud._scale - 1.2) < 1e-6, "French alias: /arc taille 120")
    e.slash("ecart 150")
    check(e.ns.db.spread == 150 and left._points[1][4] == -150, "French alias: /arc ecart 150")
    before, words = len(e.sound_files()), len(e.spoken())
    said = e.slash("sons")
    check(e.sound_files()[before:] == ["clear.ogg"] and e.spoken()[words:] == ["Missile Barrage"]
          and said == ["Clearcasting: game sound 4874.", "Missile Barrage: game voice."], "French alias: /arc sons")
    e.slash("son clear voix")
    check(e.ns.db.soundKit.clear == "voice" and e.spoken()[-1] == "Clearcasting", "French aliases: /arc son clear voix")
    e.M.advance(1.0)
    no_errors(e, "English client")

    print("Heating Up (Pyroblast stacks)")
    h = Game(pre='Mock.spells[11366].known = true')
    h.run('Mock.ns.SetZone("heat", "form", "both")')          # (the arc, and the Pyroblast icon at 3 stacks)
    h.M.advance(6)
    h.buffed()
    h.M.advance(1.2)
    check(h.S.heat == 0 and h.ns.db.learn.pyroRef is not None, "learns Pyroblast base cast ratio out of combat")
    # 1 -> 2 -> 3 stacks out of combat via aura
    h.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 1, duration = 20, expirationTime = Mock.now + 20 }')
    h.run('Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(1.0)
    check(h.S.heat == 1 and h.S.heatSource == "aura", "reads 1 Heating Up stack from aura")
    check(h.ns.Hud.heatCrystals[1].IsShown(h.ns.Hud.heatCrystals[1]) and not h.ns.Hud.pyroIcon.IsShown(h.ns.Hud.pyroIcon),
          "1 stack shows fire crystal, keeps Pyro icon hidden")
    check(len(h.S.reminders) == 0, "reminders hidden while Heating Up is active")
    h.run('Mock.auras["Échauffement"].applications = 2; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(1.0)
    check(h.S.heat == 2 and not h.ns.Hud.pyroIcon.IsShown(h.ns.Hud.pyroIcon), "2 stacks keep Pyro icon hidden")
    before_sound = len(h.sound_files())
    h.run('Mock.auras["Échauffement"].applications = 3; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(1.3)
    check(h.S.heat == 3 and h.ns.Hud.pyroIcon.on is True, "3 stacks show Pyro icon")
    check(len(h.sound_files()) == before_sound + 1 and h.sound_files()[-1] == "heat.ogg" and h.M.lastKit == 3077,
          "3 stacks play Heating Up sound (Flamestrike)")
    check(h.ns.db.learn.castTracks is True and abs((h.ns.db.learn.pyroStep or 0) - 0.25) < 0.02,
          "learns cast time reduction per Heating Up stack out of combat")
    # In combat: hidden aura, inferred via cast-time ratio under haste
    h.run('Mock.auras["Échauffement"] = nil')
    h.fight()
    h.M.advance(1.0)
    check(h.S.heat == 0, "in combat: 0 stacks when Pyroblast has full cast time")
    h.run('Mock.hasteMod = 0.7; Mock.auras["Échauffement"] = { spellId = 400624, applications = 2, duration = 20, expirationTime = Mock.now + 20 }')
    h.run('Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(1.0)
    check(h.S.heat == 2 and h.S.heatSource == "casttime", "in combat: infers 2 stacks from cast-time ratio despite haste")
    # Presence of Mind makes cast time 0: must not wipe stacks
    h.run('Mock.auras["Présence spirituelle"] = { spellId = 12043, duration = 0, expirationTime = 0 }')
    h.run('Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(1.0)
    check(h.S.heat == 2, "in combat: Presence of Mind (0 ms cast) keeps Heating Up stacks")
    h.run('Mock.auras["Présence spirituelle"] = nil; Mock.auras["Échauffement"] = nil')
    h.cast(11366)
    check(h.S.heat == 0, "casting Pyroblast consumes Heating Up stacks")
    # Glow fallback at 3 stacks
    h.run('Mock.auras["Échauffement"] = nil; Mock.overlays[11366] = true; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 11366)')
    h.M.advance(1.0)
    check(h.S.heat == 3 and h.S.heatSource == "glow", "Pyroblast button glow triggers 3 Heating Up stacks")
    # /arc sound heat + /arc diag
    said = h.slash("sound heat 8959")
    check(h.ns.db.soundKit.heat == 8959 and len(said) == 1, "/arc sound heat 8959 sets Heating Up sound")
    report = h.ns.Diag.Report()
    check("Réchauffement" in report and "Explosion pyrotechnique" in report, "/arc diag includes Heating Up and Pyroblast")
    # Regression: stale CDM false must not wipe fresh casttime stacks
    h.run('Mock.overlays[11366] = nil; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 11366)')
    h.run('''
      C_CooldownViewer = {
        GetCooldownViewerCooldownInfo = function(id)
          if id == 7001 then return { spellID = 400624 } end
          return nil
        end
      }
      local heatIcon = {
        cooldownID = 7001,
        active = true,
        stackText = nil,
        IsActive = function(self) return self.active end,
        Applications = { Applications = { GetText = function(self) return self._owner.stackText end } },
      }
      heatIcon.Applications.Applications._owner = heatIcon
      BuffIconCooldownViewer = { GetChildren = function() return heatIcon end }
      Mock.heatIcon = heatIcon
    ''')
    h.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 1, duration = 20, expirationTime = Mock.now + 20 }')
    h.M.advance(0.4)   # cdmSeen.heat = true
    h.run('Mock.heatIcon.active = false')
    h.M.advance(0.8)   # cdmGone >= 0.5 -> cdmSays("heat") == false
    h.run('Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 1 and h.S.heatSource == "casttime", "stale CDM false does not wipe fresh casttime stacks")
    # Regression: CDM icon with readable Applications text sets exact stack count
    h.run('Mock.heatIcon.active = true; Mock.heatIcon.stackText = "3"; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 3 and h.S.heatSource == "manager", "CDM icon with readable Applications sets exact Heating Up stacks")
    check("heat=actif (3)" in h.ns.Diag.Report(), "/arc diag shows CDM stack count for Heating Up")
    # Regression: secret Applications text falls back cleanly to casttime without error
    h.run('Mock.heatIcon.stackText = Mock.secret("2"); Mock.auras["Échauffement"].applications = 2; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 2 and h.S.heatSource == "casttime", "secret CDM Applications falls back cleanly to casttime")
    # Regression: timer expiry while casttime still reads 3 keeps heat == 3 without dropping to 0
    h.run('Mock.heatIcon.active = false; Mock.auras["Échauffement"].applications = 3; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    before_sound = len(h.sound_files())
    h.M.advance(21.0)
    check(h.S.heat == 3 and h.S.heatExpire is None and len(h.sound_files()) == before_sound,
          "timer expiry while casttime still reads 3 keeps Heating Up without flicker or duplicate sound")
    # Regression: Pyro -> immediate Fire Blast (2 stacks) transitions 3 -> 0 -> 2 without 0.7 s delay
    h.run('Mock.auras["Échauffement"] = nil')
    h.cast(11366, wait=0.05)
    check(h.S.heat == 0, "Pyroblast immediately clears Heating Up")
    h.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 2, duration = 20, expirationTime = Mock.now + 20 }; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 2 and h.S.heatSource == "casttime", "Pyro -> immediate Fire Blast updates to 2 stacks without 0.7 s lockout")
    # Regression: stale CDM 3-stack icon right after Pyroblast does not bounce Heating Up back to 3
    h.M.advance(0.4)   # past the previous Pyroblast's 0.5 s guard
    h.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 3, duration = 20, expirationTime = Mock.now + 20 }')
    h.run('Mock.heatIcon.active = true; Mock.heatIcon.stackText = "3"; Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 3, "3 stacks active before Pyroblast")
    h.run('Mock.auras["Échauffement"] = nil')
    h.cast(11366, wait=0.2)
    check(h.S.heat == 0, "stale CDM 3-stack icon right after Pyroblast does not bounce Heating Up back to 3")
    # Regression: reference spell becoming instant (0 ms) does not compare Pyro against another reference spell
    h.run('Mock.heatIcon.active = false; Mock.auras["Échauffement"] = { spellId = 400624, applications = 1, duration = 20, expirationTime = Mock.now + 20 }')
    h.run('Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 1, "1 stack read against Fireball")
    h.run('Mock.spells[8400].savedCast = Mock.spells[8400].cast; Mock.spells[8400].cast = 0; Mock.spells[8406].savedCast = Mock.spells[8406].cast; Mock.spells[8406].cast = 1500')
    h.run('Mock.fire("UNIT_AURA", "player", {})')
    h.M.advance(0.2)
    check(h.S.heat == 1, "Fireball instant (0 ms) does not compare Pyro against Frostbolt with Fireball's ratio")
    h.run('Mock.spells[8400].cast = Mock.spells[8400].savedCast; Mock.spells[8406].cast = Mock.spells[8406].savedCast')
    # Cleanup CDM test globals
    h.run('C_CooldownViewer = nil; BuffIconCooldownViewer = nil; Mock.heatIcon = nil')
    no_errors(h, "Heating Up")

    # Regression: lagged cast time out of combat must not corrupt pyroStep or pyroRef
    hl = Game(pre='Mock.spells[11366].known = true')
    hl.buffed()
    hl.M.advance(1.2)
    ref0 = hl.ns.db.learn.pyroRef
    hl.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 1, duration = 20, expirationTime = Mock.now + 20 }; Mock.fire("UNIT_AURA", "player", {})')
    hl.M.advance(1.3)
    check(abs((hl.ns.db.learn.pyroStep or 0) - 0.25) < 0.01, "Heating Up step learned once cast time has settled")
    hl.run('Mock.freezeCasts(0.4); Mock.auras["Échauffement"].applications = 2; Mock.fire("UNIT_AURA", "player", {})')
    hl.M.advance(0.15)
    check(abs((hl.ns.db.learn.pyroStep or 0) - 0.25) < 0.01, "lagged cast time on 1 -> 2 out of combat does not halve pyroStep")
    hl.M.advance(1.2)
    check(abs((hl.ns.db.learn.pyroStep or 0) - 0.25) < 0.01, "after settling at 2 stacks, pyroStep stays 0.25")
    hl.run('Mock.freezeCasts(0.4); Mock.auras["Échauffement"] = nil; Mock.fire("UNIT_AURA", "player", {})')
    hl.M.advance(0.15)
    check(abs(hl.ns.db.learn.pyroRef - ref0) < 0.01, "lagged cast time on 2 -> 0 expiry out of combat does not corrupt pyroRef")
    no_errors(hl, "Heating Up cast-time lag")

    wrong_heat = Game(pre='ArcanumDB = { version = 8, learn = { pyroRef = 1.0, pyroStep = 0.125, castTracks = true } }')
    check(wrong_heat.ns.db.learn.pyroRef is None and wrong_heat.ns.db.learn.pyroStep is None
          and wrong_heat.ns.db.learn.castTracks is False and wrong_heat.ns.db.version == 10,
          "upgrade to 2.4.3: pyroRef and pyroStep learned before the lag fix are dropped")

    print("Heating Up and Cooldown Manager: readings the game updates late")
    HEAT_AURA = ('Mock.auras["Échauffement"] = { spellId = 400624, applications = %d, duration = 20, '
                 'expirationTime = Mock.now + 20 }; Mock.fire("UNIT_AURA", "player", {})')
    NO_HEAT = 'Mock.auras["Échauffement"] = nil; Mock.fire("UNIT_AURA", "player", {})'

    def fire_mage(pre=""):
        """A mage who knows Pyroblast, in combat, with its base cast time and the step per stack already learned."""
        q = Game(pre="Mock.spells[11366].known = true; " + pre)
        q.buffed()
        q.M.advance(1.2)
        q.run(HEAT_AURA % 1)
        q.M.advance(1.3)
        q.run(NO_HEAT)
        q.M.advance(1.5)
        q.fight()
        q.run('Mock.heatLog = {}; Mock.ns:On("HEAT", function(n) Mock.heatLog[#Mock.heatLog + 1] = n end)')
        return q

    hi = fire_mage()
    hi.run('Mock.ns.SetZone("heat", "form", "icon")')
    hi.run(HEAT_AURA % 3)
    hi.M.advance(1.0)
    pyro = hi.ns.Hud.pyroIcon
    check(pyro._shown is True and pyro._alpha == 1, "3 stacks in combat: the Pyroblast icon shows")
    hi.run('Mock.ns.SetZone("heat", "show", false)')
    hi.M.advance(1.0)
    check(hi.ns.Hud.fight._alpha > 0.9 and pyro._shown is False and pyro._alpha == 0,
          "Heating Up turned off at 3 stacks: the Pyroblast icon goes away, even in combat")
    hi.run('Mock.ns.SetZone("heat", "show", true)')
    hi.M.advance(1.0)
    check(pyro._shown is True and pyro._alpha == 1, "turned back on: the icon is back")
    no_errors(hi, "Heating Up setting")

    for pre, label in (("Mock.castAware = false;", "cast time that does not follow the stacks"),
                       ("local info = C_Spell.GetSpellInfo; C_Spell.GetSpellInfo = function(id) local i = info(id); "
                        "if i then i.castTime = nil end; return i end;", "cast time unreadable")):
        gl = Game(pre="Mock.spells[11366].known = true; " + pre)
        gl.buffed()
        gl.M.advance(1.2)
        gl.fight()
        before = len(gl.sound_files())
        gl.run('Mock.overlays[11366] = true; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 11366)')
        gl.M.advance(10)
        check(gl.S.heat == 3 and gl.S.heatSource == "glow" and abs(gl.S.heatExpire - gl.M.now - 10) < 0.3,
              "%s: 10 s after the glow, 10 s are left (the timer runs)" % label)
        gl.M.advance(12)
        check(gl.S.heat == 3 and gl.S.heatExpire is None and len(gl.sound_files()) == before + 1,
              "%s: glow still lit after 20 s, the stacks stay without a timer, announced once" % label)
        gl.run('Mock.overlays[11366] = nil; Mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 11366)')
        no_errors(gl, "glow timer, " + label)

    for n in (1, 2, 3):
        for lag in (0.1, 0.4, 0.6):
            gh = fire_mage()
            gh.run(HEAT_AURA % n)
            gh.M.advance(1.5)
            before = len(gh.sound_files())
            gh.run('Mock.heatLog = {}; Mock.freezeCasts(%s); Mock.auras["Échauffement"] = nil' % lag)
            gh.cast(11366, 2.0)
            check(list(gh.M.heatLog.values()) == [0] and len(gh.sound_files()) == before,
                  "Pyroblast at %d stack(s), cast time updated %.1f s late: no ghost stack, no sound" % (n, lag))
    no_errors(gh, "late cast time")

    gf = fire_mage()                                        # Pyroblast at 2 stacks, then a Fire Blast crit: 2 again
    gf.run(HEAT_AURA % 2)
    gf.M.advance(1.5)
    gf.run('Mock.freezeCasts(0.1); Mock.auras["Échauffement"] = nil')
    gf.cast(11366, 0.3)
    gf.run('Mock.fire("SPELL_UPDATE_USABLE")')
    gf.M.advance(0.1)
    gf.run(HEAT_AURA % 2)
    gf.M.advance(0.2)
    check(gf.S.heat == 2, "2 new stacks right after a Pyroblast cast at 2: shown as soon as the cast time has followed")
    no_errors(gf, "new stacks after Pyroblast")

    ghosts = 0                                              # the glow, known only by asking the game once a second
    for i in range(20):
        gp = fire_mage()
        gp.run(HEAT_AURA % 3 + "; Mock.overlays[11366] = true")
        gp.M.advance(2.0 + i * 0.05)                        # the Pyroblast lands at any moment of that second
        gp.run('Mock.heatLog = {}; Mock.auras["Échauffement"] = nil; Mock.overlays[11366] = nil')
        gp.cast(11366, 2.0)
        ghosts += list(gp.M.heatLog.values()) != [0]
    check(ghosts == 0, "Pyroblast at 3 stacks: a glow read before the cast does not bring them back")
    no_errors(gp, "glow read before the cast")

    ICON = ('Mock.trackBuff(50, %d, "%s"); Mock.icon = BuffIconCooldownViewer.items[1]; Mock.icon.on = true; '
            'Mock.icon.IsActive = function() return Mock.icon.on end; ')
    for n, text in ((3, '"3"'), (2, '"2"'), (1, "nil")):    # (Blizzard's icon writes no number for one stack)
        gi = fire_mage(ICON % (400624, "Échauffement") + 'Mock.icon.Count = { GetText = function() return Mock.icon.text end };')
        gi.run("Mock.icon.on = true; Mock.icon.text = %s; " % text + HEAT_AURA % n)
        gi.M.advance(1.5)
        before = len(gi.sound_files())
        had = gi.S.heat
        gi.run('Mock.heatLog = {}; Mock.freezeCasts(0.4); Mock.auras["Échauffement"] = nil')
        gi.cast(11366, 0.3)
        gi.run('Mock.icon.on = false; Mock.icon.text = nil')
        gi.M.advance(2.0)
        check(had == n and list(gi.M.heatLog.values()) == [0] and len(gi.sound_files()) == before,
              "Pyroblast at %d stack(s), Cooldown Manager icon and cast time both late: no ghost stack" % n)
        no_errors(gi, "late icon")

    HEAT_ICON = ICON % (400624, "Échauffement")             # Presence of Mind hides the cast time: only the icon is left
    for first, label in (("false", "never lit for these stacks"), ("true", "lit, then off while the cast time still shows them")):
        ip = fire_mage(HEAT_ICON)
        ip.run("Mock.icon.on = false")
        ip.M.advance(1.0)
        ip.run("Mock.icon.on = %s; " % first + HEAT_AURA % 3)
        ip.M.advance(0.5)
        ip.run("Mock.icon.on = false")
        ip.M.advance(1.0)
        had = ip.S.heat
        ip.cast(POM, 2.0)
        check(had == 3 and ip.S.pom.active and ip.S.heat == 3,
              "Presence of Mind at 3 stacks, Cooldown Manager icon %s: the stacks stay" % label)
        no_errors(ip, "icon off during Presence of Mind")
    ie = fire_mage(HEAT_ICON)
    ie.run(HEAT_AURA % 3)
    ie.M.advance(1.0)
    ie.cast(POM, 1.0)
    had = ie.S.heat
    ie.run("Mock.icon.on = false; " + NO_HEAT)
    ie.M.advance(1.0)
    check(had == 3 and ie.S.pom.active and ie.S.heat == 0,
          "an icon that was right until then goes off during Presence of Mind: the stacks are over")
    no_errors(ie, "stacks over during Presence of Mind")

    for spell, key, aura, lasts in ((AP, "power", "Pouvoir des Arcanes", 15), (POM, "pom", "Présence spirituelle", None)):
        for late in (True, False):
            ci = Game(pre=ICON % (spell, aura))
            ci.buffed()
            ci.fight()
            ci.M.advance(0.5)
            ci.run("Mock.icon.on = false")                  # the icon has shown once, then went off: it is known to work
            ci.M.advance(2.0)
            ci.run('Mock.procLog = {}; Mock.ns:On("PROC", function(k) Mock.procLog[#Mock.procLog + 1] = "+" .. k end); '
                   'Mock.ns:On("PROC_END", function(k) Mock.procLog[#Mock.procLog + 1] = "-" .. k end)')
            ci.cast(spell, 0.3)
            if late:
                ci.run("Mock.icon.on = true")
            ci.M.advance(1.0)
            check(ci.S[key].active and list(ci.M.procLog.values()) == ["+" + key],
                  "%s cast, Cooldown Manager icon %s: active at once, without flickering" % (aura, "late" if late else "stuck off"))
            if late:
                check(ci.S[key].source == "manager", "then the icon is the source")
                ci.run('Mock.icon.on = false')
                ci.M.advance(1.0)
                check(not ci.S[key].active, "and when it goes off, %s ends" % aura)
            elif lasts:
                ci.M.advance(lasts)
                check(not ci.S[key].active, "and ends after its %d s" % lasts)
            else:
                ci.cast(WRATH)
                check(not ci.S[key].active, "and ends with the spell that spends it")
            no_errors(ci, aura)

    print("Heating Up as an arc, in the Arcane Fire cycle")
    af = fire_mage()
    hud = af.ns.Hud
    arc, pyro = hud.heatArc, hud.pyroIcon
    fires = lambda: len([c for c in hud.heatCrystals.values() if c._shown])
    for n in (1, 2, 3):
        af.run(HEAT_AURA % n)
        af.M.advance(1.0)
        check(af.S.heat == n and fires() == n and arc._shown is True and arc.time._text in ("18", "19") and not pyro._shown
              and hud.heatBar._alpha == 0, "%d stack(s): as many crystals in the arc, its seconds, no icon and no bar" % n)
    for _ in range(4):
        af.cast(AB)
    af.M.proc("Barrage de projectiles", 400588)
    af.M.advance(0.5)
    barrage = [f for f in hud.procs.values() if f["def"].key == "barrage"][0]
    low = [c._points[1][5] for c in hud.heatCrystals.values()]
    high = [c._points[1][5] for c in hud.crystals.values()]
    check(af.S.stacks == 4 and af.S.heat == 3 and barrage.on is True and arc.on is True and max(low) < 0 < min(high),
          "4 charges above, 3 stacks below and Missile Barrage on the right, all at the same time")
    af.M.resetCalls()
    af.M.ops = 0
    af.M.advance(5)
    print("        everything lit: %.1f display operations per frame" % (af.M.ops / 100))
    check(af.M.ops / 100 < 45, "everything lit: fewer than 45 display operations per frame")
    wide = arc.lit._w
    af.M.advance(4)
    check(arc.lit._w < wide - 25 and arc.lit._h == arc.unlit._h and arc.lit._points[1][1] == "RIGHT", "the arc empties from left to right")
    af.run('Mock.ns.SetZone("heat", "form", "both")')
    af.M.advance(0.5)
    check(arc._shown is True and arc.time._text == "" and pyro._shown is True and pyro.time._text != "",
          "form \"both\" at 3 stacks: the arc, and the Pyroblast icon with the seconds")
    af.run('Mock.ns.SetZone("heat", "form", "icon")')
    af.M.advance(0.5)
    check(arc._shown is False and pyro._shown is True and hud.heatBar._alpha == 1, "form \"icon\": the crystals, the bar and the icon")
    af.run('Mock.ns.SetZone("heat", "form", "arc")')
    af.run(NO_HEAT)
    af.cast(11366, 1.0)
    check(af.S.heat == 0 and arc._shown is False and fires() == 0 and barrage.on is True, "Pyroblast: the arc goes away, the rest stays")
    no_errors(af, "Arcane Fire")

    print("Heating Up: Fire Blast at 3 stacks restarts the timer")
    FIREBLAST = 2136
    left = lambda q: q.S.heatExpire - q.M.now
    RESTART = 'Mock.auras["Échauffement"].expirationTime = Mock.now + 20; '
    fb = fire_mage()
    fb.run(HEAT_AURA % 3)
    fb.M.advance(12.0)
    check(fb.S.heat == 3 and abs(left(fb) - 8) < 0.5, "3 stacks, 12 s later: 8 s left")
    fb.run(RESTART)
    fb.cast(FIREBLAST, 0.5)
    check(abs(left(fb) - 19.5) < 0.3 and fb.ns.Hud.heatArc.time._text == "19", "Fire Blast: 20 s again, on the arc too")
    fb.M.advance(12.0)
    check(fb.S.heat == 3 and abs(left(fb) - 7.5) < 0.3, "the stacks outlive their first 20 s, with the right time left")
    fb.M.setCombat(False)
    fb.M.advance(0.5)
    check(fb.ns.db.learn.heatRestart is True and "relance leur minuteur : oui" in fb.ns.Diag.Report(),
          "out of combat the aura agrees: confirmed, and written in /arc diag")
    no_errors(fb, "Fire Blast restarts the timer")

    def unmoved(q):
        """A fight that ends with the stacks still up, after a Fire Blast that did not restart their timer."""
        q.run(NO_HEAT)
        q.M.advance(1.0)
        q.fight()
        q.run(HEAT_AURA % 3)
        q.M.advance(8.0)
        q.cast(FIREBLAST, 3.0)
        during = left(q)
        q.M.setCombat(False)
        q.M.advance(0.5)
        return during

    nb = fire_mage()                                        # a client where Fire Blast does not restart it
    during = unmoved(nb)
    check(during > 16 and abs(left(nb) - 8.5) < 0.6 and nb.ns.db.learn.heatRestart is None,
          "out of combat the aura disagrees: the timer is right again, but one Fire Blast (resisted, maybe) proves nothing")
    check(unmoved(nb) > 16 and nb.ns.db.learn.heatRestart is None, "a second one: still not enough")
    unmoved(nb)
    check(nb.ns.db.learn.heatRestart is False and abs(unmoved(nb) - 9) < 0.6,
          "three in a row: learned, Fire Blast no longer restarts the timer")
    for _ in range(4):
        unmoved(fb)
    check(fb.ns.db.learn.heatRestart is True, "a client that has restarted it once: resisted Fire Blasts never undo that")
    no_errors(nb, "Fire Blast does not restart the timer")

    pl = fire_mage()                                        # 3 stacks before the fight, Fire Blast starts it
    pl.M.setCombat(False)
    pl.run(HEAT_AURA % 3)
    pl.M.advance(10.0)
    pl.cast(FIREBLAST, 0.15)                                # the aura is still read as it was before the cast
    pl.run(RESTART)
    pl.fight()
    pl.M.advance(1.0)
    check(pl.S.heat == 3 and left(pl) > 18 and pl.ns.db.learn.heatRestart is None,
          "Fire Blast as the pulling spell: 20 s again, and nothing wrong learned from the late aura")
    two = fire_mage()
    two.run(HEAT_AURA % 2)
    two.M.advance(8.0)
    end = two.S.heatExpire
    two.cast(FIREBLAST, 0.5)                                # (resisted: no new stack)
    check(two.S.heat == 2 and two.S.heatExpire == end, "Fire Blast below 3 stacks: the timer follows the count, not the cast")
    no_errors(pl, "Fire Blast pull")

    print("Blizzard's Cooldown Manager: its signals say when a buff arrives, changes or goes")
    MANAGER = 'Mock.manager(Mock.MAGE_ICONS); '
    PROCS = ('Mock.procLog = {}; Mock.ns:On("PROC", function(k) Mock.procLog[#Mock.procLog + 1] = "+" .. k end); '
             'Mock.ns:On("PROC_END", function(k) Mock.procLog[#Mock.procLog + 1] = "-" .. k end)')
    CLEAR_LOGS = "for k in pairs(Mock.heatLog or {}) do Mock.heatLog[k] = nil end; for k in pairs(Mock.procLog or {}) do Mock.procLog[k] = nil end"

    def followed_mage(pre="", run=PROCS):
        q = fire_mage(MANAGER + pre)
        q.run("local l = Mock.ns.db.learn; l.abRef, l.abStep, l.costTracks = 4, 1, true")   # (Arcane Blast's cost: known)
        q.run(run)
        q.run(CLEAR_LOGS)
        return q

    def heats(q):
        return list(q.M.heatLog.values())

    def procs(q):
        return list(q.M.procLog.values())

    PYRO_CAST = 'Mock.auras["Échauffement"] = nil; Mock.cast(11366)'
    for pre, label in (("", "manager first"), ("Mock.managerLast = true; ", "addon first")):
        m = followed_mage(pre)
        for n in (1, 2, 3):
            m.M.heatUp(1)
            m.M.advance(0.1)
            check(m.S.heat == n and m.S.heatSource == "manager" and abs(left(m) - 19.9) < 0.06,
                  "%s: stack %d counted from the signal, 20 s left" % (label, n))
            m.M.advance(3.0)
        m.run("Mock.freezeCasts(0.6); " + PYRO_CAST)
        m.M.advance(2.0)
        check(heats(m) == [1, 2, 3, 0] and procs(m) == ["+heat", "-heat"],
              "%s: the Pyroblast ends them, a late cast time does not bring them back" % label)
        no_errors(m, "signals, " + label)

    pm = followed_mage()
    pm.M.heatUp(1)
    pm.M.advance(1.0)
    pm.cast(POM, 0.5)
    pm.M.heatUp(1)
    pm.M.advance(0.1)
    two = pm.S.heat
    pm.M.heatUp(1)
    pm.M.advance(0.1)
    check(pm.S.pom.active and two == 2 and pm.S.heat == 3 and procs(pm)[-1] == "+heat",
          "stacks gained under Presence of Mind, when Pyroblast's cast time says nothing: counted at once")
    no_errors(pm, "stacks under Presence of Mind")

    # a critical Fire Blast gives two stacks at once
    for before, after in ((0, 2), (1, 3), (2, 3)):
        for lag, within in ((0, 0.2), (0.25, 0.45), (0.6, 0.9)):
            cr = followed_mage()
            for _ in range(before):
                cr.M.heatUp(1)
                cr.M.advance(1.0)
            sounds = len(cr.sound_files())
            cr.run("Mock.freezeCasts(%s); Mock.heatUp(2)" % lag)
            cr.M.advance(within)
            count = cr.S.heat
            cr.M.advance(2.0)
            check(count == after and cr.S.heat == after and abs(left(cr) - (20 - 2.0 - within)) < 0.06
                  and len(cr.sound_files()) == sounds + (after == 3),
                  "critical Fire Blast at %d stack(s), a single signal, cast time %.2f s late: %d, 20 s left" % (before, lag, after))
    no_errors(cr, "critical Fire Blast")
    ts = followed_mage()
    ts.M.heatUp(1)
    ts.M.advance(1.0)
    ts.run("Mock.freezeCasts(0.6); Mock.heatUp(1); Mock.heatUp(1)")
    ts.M.advance(0.1)
    check(ts.S.heat == 3, "two signals at the same instant: two stacks")
    me = followed_mage("Mock.managerTwice = true; ")
    me.M.target = False
    me.M.fire("PLAYER_TARGET_CHANGED")
    me.M.advance(0.2)
    me.M.heatUp(1)
    me.M.advance(1.0)
    me.run("Mock.freezeCasts(0.6); Mock.heatUp(1)")
    me.M.advance(0.1)
    check(me.S.heat == 2, "the player targets themselves, everything is said twice: one stack")
    early = followed_mage()
    early.M.heatUp(1)
    early.M.advance(2.0)
    early.run('Mock.auras["Échauffement"].applications = 2')   # the cast time moves first, the signal comes after
    early.M.fire("SPELL_UPDATE_USABLE")
    early.M.advance(0.1)
    seen = early.S.heat
    early.run('Mock.auras["Échauffement"].expirationTime = Mock.now + 20; Mock.freezeCasts(0.6); Mock.fire("UNIT_AURA", "player", {})')
    early.M.advance(0.1)
    check(seen == 2 and early.S.heat == 2 and left(early) > 19.8,
          "the cast time shows the stack before its signal comes: counted once, 20 s left")
    no_errors(early, "cast time before the signal")

    fb = followed_mage()
    for _ in range(3):
        fb.M.heatUp(1)
        fb.M.advance(4.0)
    fb.cast(FIREBLAST, 0.1)                                 # the game says nothing: nothing restarted
    kept = left(fb)
    fb.M.advance(1.0)
    fb.M.cast(FIREBLAST)
    fb.M.heatUp(1)
    fb.M.advance(0.1)
    check(abs(kept - 15.9) < 0.06 and abs(left(fb) - 19.9) < 0.06 and fb.S.heat == 3 and fb.ns.db.learn.heatRestart is True,
          "Fire Blast at 3 stacks: the timer restarts when the manager says so, not before")
    fb.M.advance(19.95)
    fb.M.expire()
    fb.M.advance(0.1)
    check(fb.S.heat == 0 and heats(fb) == [1, 2, 3, 0], "the stacks end when the game removes them")
    no_errors(fb, "restart seen by the manager")

    for first in ("false", "true"):
        ps = followed_mage("Mock.auraFirst = %s; " % first)
        for _ in range(2):
            ps.M.heatUp(1)
            ps.M.advance(1.0)
        ps.run("Mock.freezeCasts(0.6); " + PYRO_CAST)
        ps.M.advance(0.1)
        ps.M.heatUp(1)                                      # a Fireball critical right behind the Pyroblast
        ps.M.advance(2.0)
        check(heats(ps) == [1, 2, 0, 1] and ps.S.heat == 1,
              "a new stack right after a Pyroblast (aura before the cast: %s): 1, without going through 2" % first)
        ps.run('Mock.auras["Échauffement"] = { spellId = 400624, applications = 1, duration = 20, expirationTime = Mock.now + 20, instance = 9 }; '
               'Mock.freezeCasts(0.6); Mock.fire("UNIT_AURA", "player", {})')
        ps.M.advance(0.1)
        check(heats(ps) == [1, 2, 0, 1, 2], "the game replaces the aura by a new one at the same instant: a change, not an end")
        no_errors(ps, "stack behind a Pyroblast")

    for name, aura, key in (("Barrage de projectiles", 400589, "barrage"), ("Idées claires", 12536, "clear")):
        pr = followed_mage()
        pr.M.proc(name, aura)
        pr.M.advance(9.0)
        old = pr.S[key].expire - pr.M.now
        pr.M.proc(name, aura)
        pr.M.advance(0.1)
        check(abs(old - 6) < 0.06 and abs(pr.S[key].expire - pr.M.now - 14.9) < 0.06 and procs(pr) == ["+" + key],
              "%s won again while it is up: its 15 s restart, without a second alert" % name)
        pr.M.costLag = 0.6
        pr.cast(AM if key == "barrage" else FIREBALL, 0.1)
        check(not pr.S[key].active, "%s spent: gone at once" % name)
        pr.M.advance(1.5)
        check(procs(pr) == ["+" + key, "-" + key], "and a cost updated late does not light it again")
        pr.M.proc(name, aura)
        pr.M.advance(15.05)
        pr.M.expire()
        pr.M.advance(0.1)
        check(procs(pr)[2:] == ["+" + key, "-" + key], "run out: gone with the aura")
        no_errors(pr, name)

    for first in ("false", "true"):
        for same in (True, False):
            ch = followed_mage("Mock.auraFirst = %s; Mock.costLag = 0.6; " % first)
            ch.run('Mock.stackLog = {}; Mock.ns:On("STACKS", function(n) Mock.stackLog[#Mock.stackLog + 1] = n end)')
            opened = ch.M.now
            ch.M.newAuraEachCast = not same
            for n in range(4):
                ch.cast(AB, 1.5)
            check(list(ch.M.stackLog.values()) == [1, 2, 3, 4] and abs(ch.S.stacksExpire - opened - 18) < 0.06,
                  "Arcane Blast ×4 (aura before the cast: %s, new aura each time: %s): 1, 2, 3, 4, one window" % (first, not same))
            ch.M.costLag = 1.4                              # (longer than the addon allows for)
            ch.run('Mock.freezeCosts(); Mock.auras["Déflagration des Arcanes"] = nil; Mock.fire("UNIT_AURA", "player", {})')
            ch.M.advance(0.1)
            gone = ch.S.stacks
            ch.M.advance(2.0)
            check(gone == 0 and ch.S.costCount and list(ch.M.stackLog.values())[4:] == [0], "charges removed by the game: gone at once, and for good")
            ch.cast(AB, 0.1)
            check(ch.S.stacks == 1 and ch.S.stacksExpire - ch.M.now > 17.8, "the next Arcane Blast opens a new window")
            no_errors(ch, "charges followed by the manager")
    late = followed_mage()
    late.cast(AB, 1.0)
    late.run('Mock.auras["Déflagration des Arcanes"].expirationTime = Mock.now + 40')
    late.M.advance(18.0)
    check(late.S.stacks == 1 and late.S.stacksExpire is None, "charges still up after their 18 s: kept, without a timer")

    hd = followed_mage()
    hd.M.heatUp(1)
    hd.M.proc("Barrage de projectiles", 400589)
    hd.M.advance(1.0)
    hd.M.showManager(False)                                 # its icons stay lit, but no longer mean anything
    hd.M.advance(0.5)
    hd.M.heatUp(1)
    hd.M.advance(0.3)
    check(hd.S.heat == 2 and hd.S.heatSource == "casttime", "manager hidden during the fight: stacks read from the cast time again")
    hd.cast(AM, 1.0)
    check(not hd.S.barrage.active, "and a spent Missile Barrage goes, although its frozen icon is still lit")
    hd.M.showManager(True)
    hd.M.advance(1.0)
    hd.M.heatUp(1)
    hd.M.advance(0.1)
    check(hd.S.heat == 3 and hd.S.heatSource == "manager", "shown again: its signals count again")
    no_errors(hd, "manager hidden")
    nc = followed_mage("Mock.costAware = false; ")          # nothing left to see that it was spent, but the cast itself
    nc.M.proc("Barrage de projectiles", 400589)
    nc.M.advance(1.0)
    nc.M.showManager(False)
    nc.M.advance(0.5)
    lit = nc.S.barrage.active
    nc.cast(AM, 0.1)
    check(lit and not nc.S.barrage.active, "hidden, and costs that say nothing: Arcane Missiles spend the proc")
    no_errors(nc, "hidden, without costs")

    rb = followed_mage()
    rb.M.heatUp(1)
    rb.M.advance(1.0)
    hooks = rb.M.hooks
    for _ in range(5):
        rb.M.rebuildManager()                               # a full update: the icons change places, without a signal
        rb.M.advance(0.5)
    check(heats(rb) == [1] and procs(rb) == [], "the manager makes its icons again: nothing moves")
    rb.M.heatUp(1)
    rb.M.proc("Barrage de projectiles", 400589)
    rb.M.advance(0.2)
    check(rb.S.heat == 2 and procs(rb) == ["+barrage"], "an icon that changed places speaks for the buff it now shows")
    check(rb.M.hooks == hooks and hooks == 12, "each icon is listened to once (4 icons, 3 methods)")
    rb.run('Mock.auras["Échauffement"] = nil')
    rb.M.rebuildManager()
    rb.M.advance(0.3)
    check(rb.S.heat == 0, "stacks that ended without a signal: the icon that went off says it")
    no_errors(rb, "icons made again")

    df = followed_mage("Mock.managerDeaf = true; ")
    df.M.heatUp(2)
    df.M.advance(0.3)
    check(df.S.heat == 2 and df.S.heatSource == "casttime" and not df.ns.db.learn.checks.signals,
          "a client that gives no signal: the cast time counts the stacks, as before")
    df.run(PYRO_CAST)
    df.M.advance(1.5)
    check(heats(df) == [2, 0], "and the Pyroblast ends them")
    no_errors(df, "no signals")

    pull = Game(pre="Mock.spells[11366].known = true; " + MANAGER)
    pull.buffed()
    pull.M.advance(2.0)
    pull.run('Mock.heatUp(1); Mock.cast(400574); Mock.setCombat(true)')   # seen, then hidden, before the addon's next pass
    pull.M.advance(0.3)
    check(pull.S.heat == 1 and pull.S.stacks == 1, "the pulling spell's stack and charge are read before combat hides them")
    no_errors(pull, "pull")
    pull = Game(pre="Mock.spells[11366].known = true; " + MANAGER)
    pull.buffed()
    pull.M.advance(2.0)
    pull.run('Mock.auras["Déflagration des Arcanes"] = { spellId = 400574, applications = 1, duration = 18, expirationTime = Mock.now + 18 }; '
             'Mock.dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", 400574); Mock.setCombat(true); Mock.fire("UNIT_AURA", "player", {})')
    pull.M.advance(0.3)
    check(pull.S.stacks == 1, "cast before combat hides the auras, signalled after: one charge, not two")
    pull.M.setCombat(False)
    pull.M.advance(2.0)
    pull.run('Mock.heatLog = {}; Mock.ns:On("HEAT", function(n) Mock.heatLog[#Mock.heatLog + 1] = n end); '
             'Mock.auras["Échauffement"] = { spellId = 400624, applications = 2, duration = 20, expirationTime = Mock.now + 20 }')
    pull.M.advance(4.0)                                     # out of combat, the aura is read before its signal comes
    pull.run('Mock.fire("UNIT_AURA", "player", {})')
    pull.run('Mock.auras["Échauffement"].expirationTime = Mock.now + 20; Mock.fire("UNIT_AURA", "player", {})')
    pull.M.advance(0.5)
    check(heats(pull) == [2], "out of combat, the aura gives the count: a signal adds nothing to it")
    no_errors(pull, "out of combat")
    for first in ("false", "true"):                         # the pulling Arcane Blast, whichever event comes first
        for manager in ("", MANAGER):
            for before in (0, 1):
                for gap in (0, 0.1):
                    pb = Game(pre="Mock.auraFirst = %s; %s" % (first, manager))
                    pb.buffed()
                    pb.M.advance(2.0)
                    if before:
                        pb.cast(AB, 3.0)
                    pb.M.cast(AB)
                    pb.M.advance(gap)
                    pb.fight()
                    pb.M.advance(0.5)
                    check(pb.S.stacks == before + 1, "pulling with Arcane Blast at %d charge(s) (aura first: %s, manager: %s, combat %.1f s later): %d"
                          % (before, first, bool(manager), gap, before + 1))
    split = Game()                                          # the aura is read, combat starts, and only then comes the cast
    split.buffed()
    split.M.advance(2.0)
    split.run('Mock.auras["Déflagration des Arcanes"] = { spellId = 400574, applications = 1, duration = 18, expirationTime = Mock.now + 18 }; '
              'Mock.fire("UNIT_AURA", "player", {})')
    split.M.advance(0.1)
    split.run('Mock.setCombat(true); Mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", 400574)')
    split.M.advance(0.5)
    check(split.S.stacks == 1, "charge read, then combat, then the cast event: one charge")
    slow = followed_mage()
    slow.M.heatUp(3)
    slow.M.advance(1.0)
    slow.M.cast(11366)                                      # the cast is known, its effect on the aura comes later
    slow.M.advance(0.3)
    slow.run(NO_HEAT)
    slow.M.advance(1.0)
    check(heats(slow)[-2:] == [3, 0], "Pyroblast, its stacks removed 0.3 s later: they do not come back in between")
    no_errors(slow, "late removal")

    import random
    for seed in range(12):                                  # a long random fight, against what the game knows
        rnd = random.Random(seed)
        rf = followed_mage("Mock.auraFirst = %s; Mock.managerLast = %s; Mock.costLag = %s; " % (
            rnd.choice(("true", "false")), rnd.choice(("true", "false")), rnd.choice(("0", "0.3", "0.6"))))
        wrong, steps = [], 0
        for _ in range(150):
            what = rnd.choice(("fire", "fire", "crit", "pyro", "ab", "ab", "am", "barrage", "clear", "pom", "rebuild", "wait"))
            pom = rf.S.pom.active
            rf.run("Mock.freezeCasts(%s)" % rnd.choice((0, 0.2, 0.6)))
            if what == "fire" or (what == "crit" and pom):   # (two at once cannot be told under Presence of Mind)
                rf.M.heatUp(1)
            elif what == "crit":
                rf.M.heatUp(2)
            elif what == "pyro":
                rf.run(PYRO_CAST)
            elif what in ("ab", "am", "pom"):
                rf.M.cast({"ab": AB, "am": AM, "pom": POM}[what])
            elif what == "barrage":
                rf.M.proc("Barrage de projectiles", 400589)
            elif what == "clear":
                rf.M.proc("Idées claires", 12536)
            elif what == "rebuild":
                rf.M.rebuildManager()
            for _ in range(rnd.choice((6, 10, 30))):
                rf.M.advance(0.2)
                rf.M.expire()
            rf.M.advance(0.1)
            steps += 1
            truth = rf.run('local h, b = Mock.auras["Échauffement"], Mock.auras["Déflagration des Arcanes"]; '
                           'return h and h.applications or 0, h and h.expirationTime or 0, b and b.applications or 0, '
                           'Mock.auras["Barrage de projectiles"] and Mock.auras["Barrage de projectiles"].expirationTime or 0, '
                           'Mock.auras["Idées claires"] and Mock.auras["Idées claires"].expirationTime or 0')
            shown = (rf.S.heat, rf.S.heatExpire or 0, rf.S.stacks,
                     rf.S.barrage.active and (rf.S.barrage.expire or -1) or 0, rf.S.clear.active and (rf.S.clear.expire or -1) or 0)
            if any(abs(a - b) > 0.11 for a, b in zip(truth, shown)):
                wrong.append((what, truth, shown))
        check(not wrong, "random fight %d: %d steps, stacks, charges, procs and timers all as in the game%s"
              % (seed, steps, wrong and "; %d wrong, first: %s" % (len(wrong), wrong[0]) or ""))
        no_errors(rf, "random fight %d" % seed)

    busy = followed_mage()                                  # a signal every second or so, as in a real fight
    busy.M.resetCalls()
    for _ in range(10):
        busy.M.heatUp(1)
        busy.cast(AB, 0.5)
        busy.M.proc("Barrage de projectiles", 400589)
        busy.M.advance(0.5)
    calls = busy.M.totalCalls() / 10.0
    print("        manager followed, two signals per second: %.0f game calls per second" % calls)
    check(calls < 80, "manager followed: still fewer than 80 game calls per second")
    no_errors(busy, "busy fight")

    print("Blizzard's Cooldown Manager: what the player is told")
    st = followed_mage()
    st.M.advance(4.0)
    check(st.chat() == [], "manager on: nothing in the chat")
    st.slash("")
    note = st.ns.Options.ManagerText()
    check("est actif" in note, "the settings say that it is on")
    report = st.ns.Diag.Report()
    check("heat=" in report and "signaux du gestionnaire" in report, "/arc diag lists the signals received")
    st.M.managerOn = False
    st.M.showManager(False)
    st.M.advance(1.0)
    said = lambda q: [line for line in q.chat() if "gestionnaire" in line]
    check(said(st) == [], "turned off during a fight: said at the next one")
    for _ in range(3):
        st.M.setCombat(False)
        st.M.advance(2.0)
        st.M.setCombat(True)
        st.M.advance(4.0)
    check(len(said(st)) == 1 and "/console cooldownViewerEnabled 1" in said(st)[0],
          "turned off: said once in the chat, with the way to turn it on")
    st.run("Settings = Settings or {}; Settings.ADVANCED_OPTIONS_CATEGORY_ID = 12")
    check("Options > Avancées > Activer le gestionnaire de temps de recharge" in st.ns.Options.ManagerText()[0],
          "or where it is in the game's options, if they have that page")
    st.M.managerOn = True
    st.M.advance(0.5)
    check("Mode Édition > Bonus suivis > Visibilité" in st.ns.Options.ManagerText()[0], "hidden by Edit Mode: the settings say where to show it")
    st.M.showManager(True)
    for on in (True, False):
        st.M.showManager(on)
        st.M.managerOn = on
        st.M.setCombat(False)
        st.M.advance(2.0)
        st.M.setCombat(True)
        st.M.advance(4.0)
    check(len(said(st)) == 2, "back on, then off again: said once more")
    st.M.setCombat(False)
    st.M.managerOn = True
    st.run("BuffIconCooldownViewer.visibleSetting = 1")
    st.M.advance(2.0)
    check("est actif" in st.ns.Options.ManagerText(), "shown in combat only: that is enough")
    pt = Game(pre="Mock.spells[11366].known = true; Mock.manager({ Mock.MAGE_ICONS[1], Mock.MAGE_ICONS[4] })")
    pt.fight()
    pt.M.advance(4.0)
    check(len(said(pt)) == 1 and "ne suit pas : Barrage de projectiles, Idées claires." in said(pt)[0]
          and "/cdm > Bonus suivis" in said(pt)[0], "two procs are not tracked: named in the chat, with where to add them")
    pt.run("BuffBarCooldownViewer = { visibleSetting = 2, GetChildren = function() end, IsVisible = function() return false end }")
    pt.M.advance(1.0)
    check("ne suit pas" in pt.ns.Options.ManagerText()[0], "and hiding the empty bars does not change what is wrong")
    nm = Game()
    nm.fight()
    nm.M.advance(4.0)
    check(nm.chat() == [] and nm.ns.Options.ManagerText() is None, "no Cooldown Manager in this client: nothing is said")
    wa = Game(pre='Mock.class = "WARRIOR"; ' + MANAGER)
    wa.slash("demo")
    check(wa.ns.Options.ManagerText() is None, "another class trying the demo: nothing is said about it")
    for q, label in ((st, "manager on and off"), (pt, "two procs missing"), (nm, "no manager")):
        no_errors(q, label)

    print("Translations: every string has its French version")
    used, unknown = locale_keys_used()
    fr = Game()
    french = set(fr.run("local keys = {} for key in pairs(Mock.ns.L) do keys[#keys + 1] = key end return keys").values())
    missing, unused = sorted(used - french), sorted(french - used)
    check(len(used) > 0 and len(french) > 0 and not unknown,
          "the strings passed to L[...] are found in the sources (%d), the French ones in frFR.lua (%d)%s"
          % (len(used), len(french), unknown and "; lookups this check does not know: %s" % ", ".join(unknown) or ""))
    check(not missing, "every string the code passes to L[...] has a French translation%s"
          % (missing and "; missing from frFR.lua: %s" % ", ".join(repr(key) for key in missing) or ""))
    check(not unused, "every French translation is used by the code%s"
          % (unused and "; unused in frFR.lua: %s" % ", ".join(repr(key) for key in unused) or ""))

    print()
    if FAILS:
        print("%d check(s) failed:" % len(FAILS))
        for label in FAILS:
            print("  " + label)
        sys.exit(1)
    print("All tests pass.")


if __name__ == "__main__":
    main()
