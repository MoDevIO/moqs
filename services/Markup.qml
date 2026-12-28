pragma Singleton

import Quickshell

// Text from elsewhere (messages, file names, web pages) made safe for a notification's body.
Singleton {
    // notify-send's body takes markup and backslash escapes, which the text doesn't get to use.
    function plain(text: string): string {
        return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\\/g, "\\\\");
    }
}
