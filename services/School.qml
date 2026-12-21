pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.config

// Timetable, homework and exams from the class dashboard (klas.tilt.mn, the school-dash web
// app), plus homework and exams kept locally in a text file. Settings come from school.json
// next to shell.qml:
//   { "tokenCommand": "cat /run/secrets/klas-token", "homeworkFile": "/path/to/homework.txt" }
// The token (kl_…) is made on the site: Settings → API tokens. "token" works instead of
// "tokenCommand". Optional: "url" (https://klas.tilt.mn without it), "homeworkFile",
// "cancelledRooms": ["Eva"] to show lessons in those rooms as cancelled, and
// "subjects": [{ "name": "Eng", "subject": "Englisch" }], short names to type for new homework
// (the class's own short names, "E" say, work without). Its API is described at
// GET <url>/api/v1.
//
// The class's homework is ticked off on the site, for you alone, so the web app shows it too.
//
// The upcoming days' lessons as last seen are kept in $XDG_STATE_HOME/moqs/school-seen.json,
// so changes (cancelled, added, moved, new room or teacher) are notified even when they were
// made while the shell wasn't running.
Singleton {
    id: root

    readonly property string url: {
        const u = (settings.url || "https://klas.tilt.mn").trim().replace(/\/+$/, "").replace(/\/api(\/v1)?$/, "");
        return u.includes("://") ? u : `https://${u}`;
    }
    readonly property string token: (settings.token || commandToken).trim()
    readonly property bool configured: token !== ""
    property string commandToken
    // Why the token command failed (say, the secret isn't readable by this user), or "".
    property bool secretFailed
    property string secretMessage
    readonly property string secretError: secretFailed ? `Can't read the klas API token${secretMessage ? ": " + secretMessage : ""}` : ""
    property string error
    property bool loading
    property real lastRefresh: 0
    // When the timetable alone was last fetched to look for changes, and whether that's under way.
    property real lastCheck: 0
    property bool checking

    // Lessons of the fetched days, double lessons merged:
    // [{ date, start, end, subject, teachers, rooms, text, cancelled, changed }]
    // date is YYYYMMDD, start and end are HHMM (local time).
    property var lessons: []
    // Dates whose lessons have been fetched (date: true), so browsing knows what to load.
    property var loaded: ({})
    property bool loadingWeek
    // The class's homework due today or later (or without a date): [{ id, subject, text, due,
    // completed }], subject as its short name; completed is your tick on the site.
    property var remoteHomework: []
    // Short subject name to long name, from /api/v1/me and the timetable.
    property var subjectNames: ({})

    // Local homework from the text file: [{ text, subject, due, done }].
    property var localHomework: []

    // The class's exams and class tests from today on: [{ key, subject, name, text, date }],
    // subject as its short name, key the entry's id.
    property var remoteExams: []
    // Whether remoteExams has been fetched, so progress of exams no longer listed can go.
    property bool examsLoaded
    // Own exams from the text file: [{ text, subject, date, progress }], and how far along the
    // learning for the class's exams is, by key. Progress is 0..100.
    property var localExams: []
    property var examProgress: ({})

    // The lessons last seen of the days from today on: { date: [{ start, end, subject, ... }] }.
    property var seen: ({})
    property bool seenLoaded
    // Fetched days waiting for the seen file to be read: [{ lessons, start, end }].
    property var seenPending: []
    readonly property string seenPath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/school-seen.json`

    // Own and the class's exams from today on, soonest first.
    readonly property var exams: [
        ...localExams.map((e, i) => ({ local: true, index: i, subject: e.subject, text: e.text, date: e.date, progress: e.progress })),
        ...remoteExams.map(e => ({ local: false, key: e.key, subject: longName(e.subject), text: [e.name, e.text].filter(x => x).join(" · "), date: e.date, progress: examProgress[e.key] ?? 0 }))
    ].filter(e => e.date >= today).sort((a, b) => a.date - b.date)

    // Today's date and time, updated every minute.
    property date now: new Date()
    readonly property int today: dateInt(now)
    readonly property int time: now.getHours() * 100 + now.getMinutes()

    // Today until its last lesson has ended, then the next day with lessons.
    readonly property int shownDate: {
        const todays = lessons.filter(l => l.date === today && !l.cancelled);
        if (todays.length && time < Math.max(...todays.map(l => l.end)))
            return today;
        const next = lessons.find(l => l.date > today);
        return next ? next.date : 0;
    }
    // A day picked with the arrows, or 0 for shownDate.
    property int selectedDate: 0
    readonly property int viewDate: selectedDate || shownDate
    readonly property var shownLessons: lessons.filter(l => l.date === viewDate)
    // shownLessons in rows: lessons with exactly the same start and end (a cancelled lesson
    // and its replacement, say) share a row.
    readonly property var shownRows: {
        const rows = [];
        for (const l of shownLessons) {
            const row = rows.find(r => r[0].start === l.start && r[0].end === l.end);
            if (row)
                row.push(l);
            else
                rows.push([l]);
        }
        return rows;
    }

    // Rooms whose lessons count as cancelled, lower case.
    readonly property var cancelledRooms: Array.from(settings.cancelledRooms ?? []).map(r => String(r).toLowerCase())

    // Own and the class's homework together: open before done, then by due date (none last).
    readonly property var homework: [
        ...localHomework.map((h, i) => ({ local: true, index: i, text: h.text, subject: h.subject, due: h.due, done: h.done, locked: false })),
        ...remoteHomework.map(h => ({ local: false, id: h.id, text: h.text, subject: longName(h.subject), due: h.due, done: h.completed, locked: false }))
    ].sort((a, b) => a.done - b.done || (a.due || 99999999) - (b.due || 99999999))

    // Short names to type for new homework, with the subjects' full names: those of
    // "subjects" in school.json first, then the class's own short names.
    readonly property var subjects: [
        ...Array.from(settings.subjects ?? []).map(x => ({ name: String(x.name ?? ""), full: String(x.subject ?? x.untis ?? x.name ?? "") })),
        ...Object.keys(subjectNames).map(k => ({ name: k, full: subjectNames[k] }))
    ].filter(x => x.name || x.full)

    readonly property string homeworkPath: {
        const set = settings.homeworkFile.replace(/^~(?=\/)/, Quickshell.env("HOME"));
        if (set)
            return set;
        const state = Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`;
        return `${state}/moqs/homework.txt`;
    }

    // Open homework due in a lesson: due that day, for the lesson's subject.
    function homeworkFor(lesson: var): var {
        const subjects = lesson.subject.toLowerCase().split(", ");
        return homework.filter(h => !h.done && h.due === lesson.date && subjects.includes(h.subject.toLowerCase()));
    }

    function longName(short: string): string {
        return subjectNames[short] || short;
    }

    function dateInt(d: var): int {
        return d.getFullYear() * 10000 + (d.getMonth() + 1) * 100 + d.getDate();
    }

    function toDate(n: int): var {
        return new Date(Math.floor(n / 10000), Math.floor(n / 100) % 100 - 1, n % 100);
    }

    function addDays(n: int, days: int): int {
        const d = toDate(n);
        d.setDate(d.getDate() + days);
        return dateInt(d);
    }

    // How soon homework is due: "late" (overdue or today), "soon" (tomorrow), "near" (within
    // three days) or "".
    function urgency(due: int): string {
        if (!due)
            return "";
        if (due <= today)
            return "late";
        if (due === addDays(today, 1))
            return "soon";
        return due <= addDays(today, 3) ? "near" : "";
    }

    // How soon an exam is: "late" (within two days), "soon" (within a week), "near" (within
    // two weeks) or "". Exams need more lead time than homework.
    function examUrgency(date: int): string {
        if (date <= addDays(today, 2))
            return "late";
        if (date <= addDays(today, 7))
            return "soon";
        return date <= addDays(today, 14) ? "near" : "";
    }

    // "Today", "Tomorrow", "in 5 days", "in 3 weeks".
    function countdown(n: int): string {
        const days = Math.round((toDate(n) - toDate(today)) / 86400000);
        if (days <= 0)
            return "Today";
        if (days === 1)
            return "Tomorrow";
        return days < 21 ? `in ${days} days` : `in ${Math.round(days / 7)} weeks`;
    }

    // Reads a new homework entry: a subject (a short name from "subjects" or its full name)
    // and a due date are picked out of the text and removed from it. Without a date, the
    // subject's next lesson sets it. Starting with "exam:" (or "test:", "klausur:") makes it an
    // exam. Returns { exam, subject, due, guessed, text }.
    function parseEntry(input: string): var {
        const prefix = input.match(/^\s*(?:exam|test|klausur|klassenarbeit|kursarbeit)\s*:/i);
        const exam = !!prefix;
        if (prefix)
            input = input.slice(prefix[0].length);
        let text = " " + input.replace(/\s+/g, " ") + " ";
        const take = re => {
            const m = text.match(re);
            if (m)
                text = text.slice(0, m.index) + " " + text.slice(m.index + m[0].length);
            return m;
        };
        const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
        // Whole words, with the space or punctuation before them (Qt's JavaScript has no
        // lookbehind, and \b doesn't know umlauts).
        const word = (s, end) => new RegExp(`[\\s,;:(]${s}(?=${end ?? "[\\s,;:.!?)]"})`, "i");
        // A date may come with a linking word ("bis 21.11."), which goes too.
        const date = (s, end) => word(`(?:(?:bis|zum|zu|am|für|fuer|until|due|by|on)\\s+)?${s}`, end);

        // Subject, longest names first so "Evangelische Religion" beats "Religion".
        let subject = "";
        const names = [];
        for (const sub of subjects)
            for (const n of [sub.name, sub.full])
                if (n)
                    names.push({ n, full: sub.full || sub.name });
        names.sort((a, b) => b.n.length - a.n.length);
        for (const c of names)
            if (take(word(esc(c.n)))) {
                subject = c.full;
                break;
            }

        // Due date: 2026-11-21, 21.11.2026, 21.11., today/tomorrow, or a weekday.
        let due = 0;
        let m;
        if ((m = take(date("(\\d{4})-(\\d{1,2})-(\\d{1,2})")))) {
            due = Number(m[1]) * 10000 + Number(m[2]) * 100 + Number(m[3]);
        } else if ((m = take(date("(\\d{1,2})\\.(\\d{1,2})\\.(\\d{4}|\\d{2})?", "[\\s,;:!?)]")))) {
            const year = m[3] ? (m[3].length === 2 ? 2000 + Number(m[3]) : Number(m[3])) : Math.floor(today / 10000);
            due = year * 10000 + Number(m[2]) * 100 + Number(m[1]);
            // Without a year, a date that has passed means next year's.
            if (!m[3] && due < today)
                due += 10000;
        } else if (take(date("(?:übermorgen|uebermorgen)"))) {
            due = addDays(today, 2);
        } else if (take(date("(?:morgen|tomorrow)"))) {
            due = addDays(today, 1);
        } else if (take(date("(?:heute|today)"))) {
            due = today;
        } else {
            const days = [["sonntag", "sunday"], ["montag", "monday"], ["dienstag", "tuesday"], ["mittwoch", "wednesday"], ["donnerstag", "thursday"], ["freitag", "friday"], ["samstag", "saturday"]];
            for (let i = 0; i < 7 && !due; i++)
                if (take(date(`(?:${days[i].join("|")})`))) {
                    // The coming one; today's weekday means next week.
                    due = addDays(today, (i - toDate(today).getDay() + 7) % 7 || 7);
                }
        }
        // Only real dates (no 31.02.).
        if (due && dateInt(toDate(due)) !== due)
            due = 0;

        let guessed = false;
        if (!due && subject) {
            const next = lessons.find(l => l.date > today && !l.cancelled && l.subject.toLowerCase() === subject.toLowerCase());
            if (next) {
                due = next.date;
                guessed = true;
            }
        }
        return { exam, subject, due, guessed, text: text.replace(/\s+/g, " ").replace(/^[\s,;:\-–]+|[\s,;:\-–]+$/g, "") };
    }

    function isoDate(n: int): string {
        return `${Math.floor(n / 10000)}-${String(Math.floor(n / 100) % 100).padStart(2, "0")}-${String(n % 100).padStart(2, "0")}`;
    }

    function minutes(hhmm: int): int {
        return Math.floor(hhmm / 100) * 60 + hhmm % 100;
    }

    function clock(hhmm: int): string {
        return `${String(Math.floor(hhmm / 100)).padStart(2, "0")}:${String(hhmm % 100).padStart(2, "0")}`;
    }

    // "Today", "Tomorrow", a weekday within the week, otherwise the date.
    function dayName(n: int): string {
        if (!n)
            return "";
        if (n === today)
            return "Today";
        if (n === addDays(today, 1))
            return "Tomorrow";
        if (n === addDays(today, -1))
            return "Yesterday";
        const d = toDate(n);
        return n > today && n < addDays(today, 7) ? Qt.formatDate(d, "dddd") : Qt.formatDate(d, "ddd d MMM");
    }

    // The previous or next school day (weekends skipped), fetching its week if needed.
    function step(direction: int): void {
        let d = addDays(viewDate || today, direction);
        while ([0, 6].includes(toDate(d).getDay()))
            d = addDays(d, direction);
        selectedDate = d;
        if (!loaded[d])
            loadWeek(d);
    }

    function loadWeek(d: int): void {
        if (!configured || loadingWeek)
            return;
        const monday = addDays(d, -((toDate(d).getDay() + 6) % 7));
        loadingWeek = true;
        timetable(monday, addDays(monday, 6), () => loadingWeek = false);
    }

    // Fetches the lessons from start to end (62 days at most) and puts them in place of those
    // days' old ones.
    function timetable(start: int, end: int, done: var): void {
        api("GET", `/lessons?from=${isoDate(start)}&to=${isoDate(end)}`, res => {
            const raw = res?.lessons;
            if (!Array.isArray(raw)) {
                error = "Unexpected answer from klas";
                done();
                return;
            }
            const fetched = merge(raw);
            noteChanges(fetched, start, end);
            lessons = lessons.filter(l => l.date < start || l.date > end).concat(fetched).sort((a, b) => a.date - b.date || a.start - b.start);
            const marks = Object.assign({}, loaded);
            for (let d = start; d <= end; d = addDays(d, 1))
                marks[d] = true;
            loaded = marks;
            const names = Object.assign({}, subjectNames);
            for (const l of raw)
                if (l.subject && l.subjectName && !names[l.subject])
                    names[l.subject] = l.subjectName;
            subjectNames = names;
            done();
        }, done);
    }

    // Refresh when shown, unless the data is only a few minutes old.
    function refreshIfStale(): void {
        if (Date.now() - lastRefresh > 2 * 60 * 1000)
            refresh();
    }

    // Fetches only the coming days' lessons, often, so timetable changes are notified soon
    // after they're made; homework, exams and subjects wait for the next refresh.
    function checkChanges(): void {
        if (!configured || loading || checking)
            return;
        checking = true;
        lastCheck = Date.now();
        timetable(today, addDays(today, Config.school.days), () => checking = false);
    }

    function refresh(): void {
        if (!configured || loading)
            return;
        loading = true;
        // Also on failure, so a wrong token isn't retried every minute.
        lastRefresh = Date.now();
        lastCheck = lastRefresh;
        let pending = 3;
        const finish = () => {
            if (--pending === 0)
                loading = false;
        };
        // From a week back, for browsing to past days.
        timetable(addDays(today, -7), addDays(today, Config.school.days), finish);
        api("GET", "/me", res => {
            const names = Object.assign({}, subjectNames);
            for (const su of res?.subjects ?? [])
                if (su.subject && su.name)
                    names[su.subject] = su.name;
            subjectNames = names;
            finish();
        }, finish);
        // Homework by the day it's due, exams and class tests by their day.
        api("GET", `/items?from=${isoDate(today)}&to=${isoDate(addDays(today, Config.school.examDays))}`, res => {
            const items = res?.items;
            if (!Array.isArray(items)) {
                error = "Unexpected answer from klas";
                finish();
                return;
            }
            const day = d => d ? Number(String(d).replace(/-/g, "")) : 0;
            remoteHomework = items.filter(i => i.kind === "homework").map(i => ({
                id: String(i.id),
                subject: i.subject ?? "",
                text: (i.title ?? "").trim(),
                due: day(i.day),
                completed: !!i.done
            })).sort((a, b) => (a.due || 99999999) - (b.due || 99999999));
            remoteExams = items.filter(i => (i.kind === "exam" || i.kind === "classwork") && i.day).map(i => ({
                key: String(i.id),
                subject: i.subject ?? "",
                name: (i.title ?? "").trim(),
                // Its first line: the rest is more than the list has room for.
                text: (i.body ?? "").trim().split("\n")[0].trim(),
                date: day(i.day)
            })).sort((a, b) => a.date - b.date);
            examsLoaded = true;
            finish();
        }, finish);
    }

    // Lessons with the same details, one right after the other (up to a break of
    // Config.school.mergeGap minutes), become one long lesson, even when other lessons
    // overlap them (a cancelled double lesson and its replacement). The API's lessons have
    // their times in UTC; these are in local time.
    function merge(raw: var): var {
        const hhmm = iso => {
            const d = new Date(iso);
            return d.getHours() * 100 + d.getMinutes();
        };
        const all = raw.map(l => ({
            date: Number(String(l.day).replace(/-/g, "")),
            start: hhmm(l.start),
            end: hhmm(l.end),
            subject: l.subjectName || l.subject || "Lesson",
            teachers: l.teacher ?? "",
            rooms: l.room ?? "",
            text: l.info ?? "",
            cancelled: !!l.cancelled || String(l.room ?? "").split(/\s*,\s*/).some(r => root.cancelledRooms.includes(r.toLowerCase())),
            changed: false
        })).sort((a, b) => a.date - b.date || a.start - b.start);
        const key = l => [l.subject, l.teachers, l.rooms, l.text, l.cancelled, l.changed].join("\u0001");
        const out = [];
        for (const l of all) {
            const prev = out.slice().reverse().find(p => p.date === l.date && key(p) === key(l) && minutes(l.start) - minutes(p.end) <= Config.school.mergeGap);
            if (prev)
                prev.end = Math.max(prev.end, l.end);
            else
                out.push(l);
        }
        return out;
    }

    // Compares fetched lessons of start..end with those last seen, notifies about the days
    // that changed and remembers the new ones. Only days from today to Config.school.days
    // ahead are kept; a day not seen before (just come into range) isn't notified about.
    function noteChanges(fetched: var, start: int, end: int): void {
        if (!seenLoaded) {
            seenPending = [...seenPending, { lessons: fetched, start, end }];
            return;
        }
        const last = addDays(today, Config.school.days);
        const next = {};
        for (const d in seen)
            if (Number(d) >= today)
                next[d] = seen[d];
        const snap = l => ({ start: l.start, end: l.end, subject: l.subject, teachers: l.teachers, rooms: l.rooms, text: l.text, cancelled: l.cancelled });
        for (let d = Math.max(start, today); d <= Math.min(end, last); d = addDays(d, 1)) {
            const now = fetched.filter(l => l.date === d).map(snap);
            if (seen[d]) {
                const lines = describeChanges(seen[d], now, d);
                if (lines.length)
                    Quickshell.execDetached(["notify-send", "-a", "School", "-i", "x-office-calendar", `Timetable changed: ${dayName(d)}`, lines.join("\n")]);
            }
            next[d] = now;
        }
        seen = next;
        seenFile.setText(JSON.stringify(next) + "\n");
    }

    // What changed between two versions of a day's lessons, one line each, by time. Lessons
    // of today that are over don't count.
    function describeChanges(before: var, after: var, date: int): var {
        const upcoming = l => date !== today || l.end > time;
        const old = before.filter(upcoming);
        const cur = after.filter(upcoming);
        const pairs = [];
        const take = (same) => {
            for (const n of cur.slice()) {
                const i = old.findIndex(o => same(o, n));
                if (i < 0)
                    continue;
                pairs.push([old.splice(i, 1)[0], n]);
                cur.splice(cur.indexOf(n), 1);
            }
        };
        // The same lesson first, then the same subject at another time.
        take((o, n) => o.start === n.start && o.end === n.end && o.subject === n.subject && o.cancelled === n.cancelled);
        take((o, n) => o.start === n.start && o.end === n.end && o.subject === n.subject);
        take((o, n) => o.subject === n.subject);
        const at = l => `${l.subject} ${clock(l.start)}`;
        const out = [];
        const add = (when, line) => out.push({ when, line });
        for (const [o, n] of pairs) {
            if (!o.cancelled && n.cancelled) {
                add(n.start, `${at(n)} cancelled`);
                continue;
            }
            if (o.cancelled && !n.cancelled)
                add(n.start, `${at(n)} takes place again`);
            else if (n.cancelled)
                continue;
            if (o.start !== n.start || o.end !== n.end)
                add(n.start, `${n.subject} moved to ${clock(n.start)}–${clock(n.end)} (was ${clock(o.start)})`);
            if (o.rooms !== n.rooms)
                add(n.start, `${at(n)} in ${n.rooms || "no room"}${o.rooms ? ` (was ${o.rooms})` : ""}`);
            if (o.teachers !== n.teachers)
                add(n.start, `${at(n)} with ${n.teachers || "no teacher"}${o.teachers ? ` (was ${o.teachers})` : ""}`);
            if (o.text !== n.text && n.text)
                add(n.start, `${at(n)}: ${n.text}`);
        }
        for (const n of cur)
            add(n.start, n.cancelled ? `${at(n)} cancelled` : `${at(n)}–${clock(n.end)} added${n.rooms ? ` in ${n.rooms}` : ""}${n.teachers ? ` with ${n.teachers}` : ""}`);
        for (const o of old)
            if (!o.cancelled)
                add(o.start, `${at(o)} dropped`);
        return out.sort((a, b) => a.when - b.when).map(x => x.line);
    }

    // The seen file is read (or there is none yet): compare what was fetched meanwhile.
    function seenReady(): void {
        if (seenLoaded)
            return;
        seenLoaded = true;
        for (const p of seenPending)
            noteChanges(p.lessons, p.start, p.end);
        seenPending = [];
    }

    // Calls klas's API (/api/v1 + path): done(the JSON reply) on success, else error is set
    // and failed() called.
    function api(method: string, path: string, done: var, failed: var): void {
        const base = url;
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            let res = null;
            try {
                res = JSON.parse(xhr.responseText);
            } catch (e) {}
            if (xhr.status >= 200 && xhr.status < 300 && res !== null) {
                error = "";
                done(res);
                return;
            }
            if (xhr.status === 0)
                error = `Can't reach ${base}`;
            else if (xhr.status === 401)
                error = `klas doesn't take the token: ${res?.error ?? "401"}`;
            else if (res?.error)
                error = res.error;
            // A web page rather than the API's JSON ("url" not the web app's address, say).
            else if (res === null && xhr.responseText.trim())
                error = `${base} answers with a web page, not klas's API`;
            else
                error = `klas answered ${xhr.status}`;
            failed?.();
        };
        xhr.open(method, `${base}/api/v1${path}`);
        xhr.timeout = 20000;
        xhr.setRequestHeader("Authorization", `Bearer ${token}`);
        xhr.send();
    }

    // Local homework file. One entry per line, "[ ]" to do and "[x]" done:
    //   [ ] 2026-11-21 | Englisch | S. 42 Nr. 3
    // Date and subject may be empty ("[ ] - | | text"), or left out for plain "[ ] text".
    // Exams have the learning progress in the brackets, own ones the same fields as homework,
    // the class's their id (anything after it is a reminder):
    //   [exam 40%] 2026-12-03 | Mathematik | Kurvendiskussion
    //   [exam 60%] klas:<id>
    // Lines left from WebUntis ("untis:<id>") are dropped.
    function parseHomework(text: string): void {
        const local = [];
        const exams = [];
        const progress = {};
        for (const line of text.split("\n")) {
            const x = line.match(/^\s*\[exam(?:\s+(\d+)%?)?\]\s?(.*)$/i);
            if (x) {
                const p = Math.max(0, Math.min(100, Number(x[1] ?? 0)));
                const remote = x[2].match(/^klas:(\S+)/);
                const parts = x[2].match(/^\s*(\d{4}-\d{2}-\d{2})\s*\|\s*(.*?)\s*\|\s*(.*)$/);
                if (remote)
                    progress[remote[1]] = p;
                else if (parts && !/^untis:/.test(x[2]))
                    exams.push({ date: Number(parts[1].replace(/-/g, "")), subject: parts[2], text: parts[3].trim(), progress: p });
                continue;
            }
            const m = line.match(/^\s*\[([ xX])\]\s?(.*)$/);
            if (!m)
                continue;
            const done = m[1] !== " ";
            if (m[2].trim() && !/^untis:/.test(m[2])) {
                const parts = m[2].match(/^\s*(\d{4}-\d{2}-\d{2}|-)?\s*\|\s*(.*?)\s*\|\s*(.*)$/);
                const due = parts?.[1] && parts[1] !== "-" ? Number(parts[1].replace(/-/g, "")) : 0;
                local.push(parts ? { text: parts[3].trim(), subject: parts[2], due, done } : { text: m[2].trim(), subject: "", due: 0, done });
            }
        }
        localHomework = local;
        localExams = exams;
        examProgress = progress;
    }

    function saveHomework(): void {
        const lines = ["# moqs homework. One per line, \"[ ]\" to do and \"[x]\" done: \"[ ] 2026-11-21 | Englisch | S. 42 Nr. 3\".", "# Exams with how far the learning is: \"[exam 40%] 2026-12-03 | Mathematik | Kurvendiskussion\", \"[exam 40%] klas:<id>\" for the class's.", ...localHomework.map(h => `[${h.done ? "x" : " "}] ${h.due ? isoDate(h.due) : "-"} | ${h.subject.replace(/\|/g, "/")} | ${h.text}`)];
        for (const e of localExams)
            lines.push(`[exam ${e.progress}%] ${isoDate(e.date)} | ${e.subject.replace(/\|/g, "/")} | ${e.text}`);
        for (const key of Object.keys(examProgress)) {
            const e = remoteExams.find(r => r.key === key);
            // Exams that have passed (or were deleted) drop out once klas no longer lists them.
            if (e || !examsLoaded)
                lines.push(`[exam ${examProgress[key]}%] klas:${key}${e ? `  ${[longName(e.subject), e.name].filter(x => x).join(": ")}` : ""}`);
        }
        homeworkFile.setText(lines.join("\n") + "\n");
    }

    // Adds an entry from typed text; false (and nothing added) without a subject or date.
    function addHomework(input: string): bool {
        const e = parseEntry(input);
        if (!e.subject || !e.due)
            return false;
        if (e.exam) {
            localExams = [...localExams, { text: e.text, subject: e.subject, date: e.due, progress: 0 }];
            saveHomework();
            return true;
        }
        localHomework = [{ text: e.text, subject: e.subject, due: e.due, done: false }, ...localHomework];
        saveHomework();
        return true;
    }

    function removeHomework(index: int): void {
        localHomework = localHomework.filter((_, i) => i !== index);
        saveHomework();
    }

    function removeExam(index: int): void {
        localExams = localExams.filter((_, i) => i !== index);
        saveHomework();
    }

    // Sets how far the learning for an exam (an entry of exams) is, 0..100.
    function setExamProgress(exam: var, value: int): void {
        value = Math.max(0, Math.min(100, Math.round(value)));
        if (exam.local) {
            localExams = localExams.map((e, i) => i === exam.index ? Object.assign({}, e, { progress: value }) : e);
        } else {
            const p = Object.assign({}, examProgress);
            p[exam.key] = value;
            examProgress = p;
        }
        saveHomework();
    }

    function toggle(entry: var): void {
        if (entry.local) {
            localHomework = localHomework.map((h, i) => i === entry.index ? Object.assign({}, h, { done: !h.done }) : h);
            saveHomework();
        } else {
            // Ticked on the site, for you alone: shown at once, undone if klas refuses.
            const set = done => remoteHomework = remoteHomework.map(h => h.id === entry.id ? Object.assign({}, h, { completed: done }) : h);
            const done = !entry.done;
            set(done);
            api(done ? "PUT" : "DELETE", `/items/${encodeURIComponent(entry.id)}/done`, () => {}, () => set(!done));
        }
    }

    onTokenChanged: if (token) refresh()
    Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", seenPath.replace(/\/[^\/]*$/, "")])
    onHomeworkPathChanged: Quickshell.execDetached(["mkdir", "-p", homeworkPath.replace(/\/[^\/]*$/, "")])

    Timer {
        running: true
        repeat: true
        interval: 60 * 1000
        onTriggered: {
            const day = root.today;
            root.now = new Date();
            // A new day needs a new timetable.
            if (root.today !== day || Date.now() - root.lastRefresh > Config.school.refresh * 60 * 1000)
                root.refresh();
            else if (Date.now() - root.lastCheck > Config.school.changeCheck * 60 * 1000 - 5000)
                root.checkChanges();
        }
    }

    FileView {
        id: homeworkFile

        path: root.homeworkPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseHomework(text())
    }

    FileView {
        id: seenFile

        path: root.seenPath
        printErrors: false
        onLoaded: {
            try {
                root.seen = JSON.parse(text()) ?? {};
            } catch (e) {}
            root.seenReady();
        }
        onLoadFailed: root.seenReady()
    }

    FileView {
        path: Quickshell.shellPath("school.json")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()

        JsonAdapter {
            id: settings

            property string url
            property string token
            property string tokenCommand
            property string homeworkFile
            property var cancelledRooms: []
            property var subjects: []

            // Set the command here: a binding on it would update only after this handler runs.
            onTokenCommandChanged: {
                if (!tokenCommand)
                    return;
                tokenProc.command = ["sh", "-c", tokenCommand];
                tokenProc.running = true;
            }
        }
    }

    Process {
        id: tokenProc

        stdout: StdioCollector {
            onStreamFinished: root.commandToken = text.split("\n")[0]
        }

        stderr: StdioCollector {
            onStreamFinished: root.secretMessage = text.trim().split("\n")[0].replace(/^(cat|sh): /, "")
        }

        onStarted: root.secretFailed = false
        onExited: code => root.secretFailed = code !== 0
    }
}
