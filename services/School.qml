pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.config

// Timetable, homework and exams from the class dashboard (klas.tilt.mn, the school-dash web
// app). Settings come from school.json next to shell.qml:
//   { "tokenCommand": "cat /run/secrets/klas-token" }
// The token (kl_…) is made on the site: Settings → API tokens. "token" works instead of
// "tokenCommand". Optional: "url" (https://klas.tilt.mn without it),
// "cancelledRooms": ["Eva"] to show lessons in those rooms as cancelled, and
// "subjects": [{ "name": "Eng", "subject": "Englisch" }], short names to type for new homework
// (the class's own short names, "E" say, work without). Its API is described at
// GET <url>/api/v1.
//
// Everything lives on the site: homework is ticked off there (for you alone), entries typed
// here are made there (only for you, unless the text starts with "!"), and any entry can be
// renamed (a new revision, as "suggest an edit" on the site) and your own deleted. Only how
// far your learning for an exam is stays here, in $XDG_STATE_HOME/moqs/exam-progress.json.
//
// The upcoming days' lessons as last seen are kept in $XDG_STATE_HOME/moqs/school-seen.json,
// so changes (cancelled, added, moved, new room or teacher) are notified even when they were
// made while the shell wasn't running. Homework still open for the next day is reminded of once
// a day, from Config.school.remindAt on; the day of the last reminder is in homework-reminded.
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
    // Homework due today or later, and what's still open of the last Config.school.overdueDays
    // days: [{ id, subject, text, due, done, mine,
    // shared }], subject as its short name; done is your tick on the site, mine whether you
    // made it (so may delete it), shared whether the class sees it.
    property var remoteHomework: []
    // Short subject name to long name, from /api/v1/me and the timetable.
    property var subjectNames: ({})

    // Exams from today on: [{ id, subject, text, date, mine, shared }], subject as its short
    // name.
    property var remoteExams: []
    // Whether remoteExams has been fetched, so progress of exams no longer listed can go.
    property bool examsLoaded
    // How far the learning for each exam is, by id, 0..100.
    property var examProgress: ({})
    readonly property string progressPath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/exam-progress.json`
    // An entry typed here is being sent.
    property bool adding
    // Why klas turned down a change (a new entry, a rename, a tick), for a while, or "".
    property string refusal

    // The lessons last seen of the days from today on: { date: [{ start, end, subject, ... }] }.
    property var seen: ({})
    property bool seenLoaded
    // Fetched days waiting for the seen file to be read: [{ lessons, start, end }].
    property var seenPending: []
    readonly property string seenPath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/school-seen.json`

    // Exams from today on, soonest first.
    readonly property var exams: remoteExams.map(e => ({ id: e.id, subject: longName(e.subject), text: e.text, note: e.note, date: e.date, mine: e.mine, shared: e.shared, progress: examProgress[e.id] ?? 0 })).filter(e => e.date >= today).sort((a, b) => a.date - b.date)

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

    // The timetable is asked for on this screen, by the lesson in the bar (which
    // closes it again too) or the homework reminder.
    signal timetableWanted(screen: string, toggle: bool)

    // The day homework was last reminded of, or -1 until that's known.
    property int remindedOn: -1

    function remind(): void {
        if (remindedOn < 0 || remindedOn === today || !examsLoaded || Config.school.remindAt < 0 || time < Config.school.remindAt)
            return;
        const due = homework.filter(h => !h.done && h.due === addDays(today, 1));
        if (!due.length)
            return;
        remindedOn = today;
        remindedFile.setText(`${today}\n`);
        reminder.command = ["notify-send", "-a", "Homework", "-i", "x-office-calendar", "-A", "default=Open", "--", `${due.length} due tomorrow`, Markup.plain(due.map(h => `${h.subject}: ${h.text}`).join("\n"))];
        reminder.running = true;
    }

    // notify-send waits for a click on the notification and prints the action.
    Process {
        id: reminder

        stdout: StdioCollector {
            onStreamFinished: if (text.trim() === "default")
                root.timetableWanted(Hyprland.focusedMonitor?.name ?? "", false)
        }
    }

    FileView {
        id: remindedFile

        path: root.seenPath.replace(/[^\/]*$/, "homework-reminded")
        printErrors: false
        onLoaded: {
            root.remindedOn = Number(text().trim()) || 0;
            root.remind();
        }
        onLoadFailed: {
            root.remindedOn = 0;
            root.remind();
        }
    }

    // For the bar: "Maths · 12 min left" in a lesson, "Maths · R 204 · in 8 min" up to
    // Config.school.soon minutes before one, else "".
    function nowOrNext(at: date): string {
        const day = dateInt(at);
        const t = at.getHours() * 60 + at.getMinutes();
        const todays = lessons.filter(l => l.date === day && !l.cancelled);
        const names = list => list.map(l => l.subject).filter((s, i, a) => a.indexOf(s) === i).join(", ");
        const running = todays.filter(l => minutes(l.start) <= t && t < minutes(l.end));
        if (running.length)
            return `${names(running)} · ${Math.min(...running.map(l => minutes(l.end))) - t} min left`;
        const first = Math.min(...todays.map(l => minutes(l.start)).filter(m => m > t));
        if (first - t > Config.school.soon)
            return "";
        const next = todays.filter(l => minutes(l.start) === first);
        return [names(next), next.length === 1 ? next[0].rooms : "", `in ${first - t} min`].filter(x => x).join(" · ");
    }

    // Rooms whose lessons count as cancelled, lower case.
    readonly property var cancelledRooms: Array.from(settings.cancelledRooms ?? []).map(r => String(r).toLowerCase())

    // Homework: open before done, then by due date (none last).
    readonly property var homework: remoteHomework.map(h => Object.assign({}, h, { subject: longName(h.subject) })).sort((a, b) => a.done - b.done || (a.due || 99999999) - (b.due || 99999999))

    // Short names to type for new homework, with the subjects' full names: those of
    // "subjects" in school.json first, then the class's own short names.
    readonly property var subjects: [
        ...Array.from(settings.subjects ?? []).map(x => ({ name: String(x.name ?? ""), full: String(x.subject ?? x.untis ?? x.name ?? "") })),
        ...Object.keys(subjectNames).map(k => ({ name: k, full: subjectNames[k] }))
    ].filter(x => x.name || x.full)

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
    // exam; starting with "!" shares it with the class. Returns { exam, shared, subject, due,
    // guessed, text }.
    function parseEntry(input: string): var {
        const bang = input.match(/^\s*!/);
        const shared = !!bang;
        if (bang)
            input = input.slice(bang[0].length);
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
        return { exam, shared, subject, due, guessed, text: text.replace(/\s+/g, " ").replace(/^[\s,;:\-–]+|[\s,;:\-–]+$/g, "") };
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
        // Homework by the day it's due, exams and class tests by their day; from a while back,
        // for homework that's overdue.
        api("GET", `/items?from=${isoDate(addDays(today, -Config.school.overdueDays))}&to=${isoDate(addDays(today, Config.school.examDays))}`, res => {
            const items = res?.items;
            if (!Array.isArray(items)) {
                error = "Unexpected answer from klas";
                finish();
                return;
            }
            // What's overdue and ticked off goes with the next refresh, not at once, so a wrong
            // tick can be taken back.
            remoteHomework = items.filter(i => i.kind === "homework").map(homeworkOf).filter(h => !h.done || !h.due || h.due >= today);
            remoteExams = items.filter(i => i.kind === "exam" && i.day).map(examOf);
            examsLoaded = true;
            remind();
            finish();
        }, finish);
    }

    function dayOf(d: var): int {
        return d ? Number(String(d).replace(/-/g, "")) : 0;
    }

    // The API's entries, as homework and exams keep them.
    function homeworkOf(i: var): var {
        return { id: String(i.id), subject: i.subject ?? "", text: (i.title ?? "").trim(), due: dayOf(i.day), done: !!i.done, mine: !!i.mine, shared: !i.private };
    }

    function examOf(i: var): var {
        // The text's first line: the rest is more than the list has room for.
        return { id: String(i.id), subject: i.subject ?? "", text: (i.title ?? "").trim(), note: (i.body ?? "").trim().split("\n")[0].trim(), date: dayOf(i.day), mine: !!i.mine, shared: !i.private };
    }

    // Puts an entry the API sent back in place of the one with its id (or adds it).
    function takeItem(i: var): void {
        const id = String(i.id);
        if (i.kind === "homework")
            remoteHomework = [...remoteHomework.filter(h => h.id !== id), homeworkOf(i)];
        else if (i.kind === "exam" && i.day)
            remoteExams = [...remoteExams.filter(e => e.id !== id), examOf(i)];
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
                    Quickshell.execDetached(["notify-send", "-a", "School", "-i", "x-office-calendar", `Timetable changed: ${dayName(d)}`, Markup.plain(lines.join("\n"))]);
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

    // Calls klas's API (/api/v1 + path), with body as JSON if given: done(the JSON reply) on
    // success, else error is set and failed() called.
    function api(method: string, path: string, done: var, failed: var, body: var): void {
        const base = url;
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            let res = null;
            try {
                res = JSON.parse(xhr.responseText);
            } catch (e) {}
            const reading = method === "GET";
            if (xhr.status >= 200 && xhr.status < 300 && res !== null) {
                if (reading)
                    error = "";
                done(res);
                return;
            }
            let why;
            if (xhr.status === 0)
                why = `Can't reach ${base}`;
            else if (xhr.status === 401)
                why = `klas doesn't take the token: ${res?.error ?? "401"}`;
            else if (res?.error)
                why = res.error;
            // A web page rather than the API's JSON ("url" not the web app's address, say).
            else if (res === null && xhr.responseText.trim())
                why = `${base} answers with a web page, not klas's API`;
            else
                why = `klas answered ${xhr.status}`;
            // A change turned down is said for a while, by the homework; reading fails show
            // in place of the timetable.
            if (reading) {
                error = why;
            } else {
                refusal = why;
                refusalTimer.restart();
            }
            failed?.();
        };
        xhr.open(method, `${base}/api/v1${path}`);
        xhr.timeout = 20000;
        xhr.setRequestHeader("Authorization", `Bearer ${token}`);
        if (body !== undefined && body !== null)
            xhr.setRequestHeader("Content-Type", "application/json");
        xhr.send(body !== undefined && body !== null ? JSON.stringify(body) : "");
    }

    function saveProgress(): void {
        const keep = {};
        // Exams that have passed (or were deleted) drop out once klas no longer lists them.
        for (const id of Object.keys(examProgress))
            if (!examsLoaded || remoteExams.some(e => e.id === id))
                keep[id] = examProgress[id];
        progressFile.setText(JSON.stringify(keep) + "\n");
    }

    // Adds an entry from typed text on klas: false (and nothing sent) without a subject, a date
    // or a task; done() once klas has it.
    function addHomework(input: string, done: var): bool {
        const e = parseEntry(input);
        if (!e.subject || !e.due || !e.text || adding || !configured)
            return false;
        // klas files entries under the class's short subject names.
        const full = e.subject.toLowerCase();
        const subject = Object.keys(subjectNames).find(k => k.toLowerCase() === full || String(subjectNames[k]).toLowerCase() === full) ?? e.subject;
        adding = true;
        api("POST", "/items", item => {
            adding = false;
            takeItem(item);
            done?.();
        }, () => adding = false, { kind: e.exam ? "exam" : "homework", title: e.text, subject, day: isoDate(e.due), private: !e.shared });
        return true;
    }

    // Renames an entry of homework or exams: a new revision on klas, seen by whoever sees it.
    function rename(entry: var, title: string): void {
        title = title.replace(/\s+/g, " ").trim();
        if (!title || title === entry.text)
            return;
        api("PATCH", `/items/${encodeURIComponent(entry.id)}`, item => takeItem(item), null, { title });
    }

    // Deletes an entry you made.
    function remove(entry: var): void {
        if (!entry.mine)
            return;
        api("DELETE", `/items/${encodeURIComponent(entry.id)}`, () => {
            remoteHomework = remoteHomework.filter(h => h.id !== entry.id);
            remoteExams = remoteExams.filter(e => e.id !== entry.id);
        });
    }

    // Sets how far the learning for an exam (an entry of exams) is, 0..100.
    function setExamProgress(exam: var, value: int): void {
        const p = Object.assign({}, examProgress);
        p[exam.id] = Math.max(0, Math.min(100, Math.round(value)));
        examProgress = p;
        saveProgress();
    }

    // Ticks homework off on the site, for you alone: shown at once, undone if klas refuses.
    function toggle(entry: var): void {
        const set = done => remoteHomework = remoteHomework.map(h => h.id === entry.id ? Object.assign({}, h, { done }) : h);
        const done = !entry.done;
        set(done);
        api(done ? "PUT" : "DELETE", `/items/${encodeURIComponent(entry.id)}/done`, () => {}, () => set(!done));
    }

    // Together with configured, which may only follow the token after its handler has run.
    onTokenChanged: Qt.callLater(refresh)
    onConfiguredChanged: Qt.callLater(refresh)
    Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", seenPath.replace(/\/[^\/]*$/, "")])

    Timer {
        running: true
        repeat: true
        interval: 60 * 1000
        onTriggered: {
            const day = root.today;
            root.now = new Date();
            root.remind();
            // A new day needs a new timetable.
            if (root.today !== day || Date.now() - root.lastRefresh > Config.school.refresh * 60 * 1000)
                root.refresh();
            else if (Date.now() - root.lastCheck > Config.school.changeCheck * 60 * 1000 - 5000)
                root.checkChanges();
        }
    }

    Timer {
        id: refusalTimer

        interval: 8000
        onTriggered: root.refusal = ""
    }

    FileView {
        id: progressFile

        path: root.progressPath
        printErrors: false
        onLoaded: {
            try {
                root.examProgress = JSON.parse(text()) ?? {};
            } catch (e) {}
        }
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
