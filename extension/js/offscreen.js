/* The hidden extension page that js/background.js opens (Chrome only) when
   its own request to the shse server fails.  See the comment there.

   It answers {type:'shse-post-offscreen', url, data} from the background
   script with {ok:true, data} or {ok:false, error, network}.  The url has
   already been checked against the configured server by the background
   script, and messages from anywhere else are ignored. */

chrome.runtime.onMessage.addListener(function(msg, sender, sendResponse) {
    if (!msg || msg.type !== 'shse-post-offscreen')
        return;   // not for this listener

    // only the extension's own background script: not a content script in a tab
    if (!sender || sender.id !== chrome.runtime.id || sender.tab)
        return;

    var body = new URLSearchParams(), d = msg.data || {}, k;
    for (k in d)
        if (d[k] !== undefined && d[k] !== null)
            body.append(k, String(d[k]));

    fetch(msg.url, {method:'POST', body:body, credentials:'omit'}).then(function(r) {
        if (!r.ok) {
            var e = new Error('HTTP ' + r.status);
            e.http = true;
            throw e;
        }
        return r.json();
    }).then(function(data) {
        sendResponse({ok:true, data:data});
    }).catch(function(e) {
        sendResponse({ok:false, error:String(e && e.message ? e.message : e), network: !e.http});
    });

    return true;   // the reply is sent later
});
