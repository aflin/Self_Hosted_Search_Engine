chrome.webRequest.onBeforeRequest.addListener(
    function(o) {
        let message = null;
        const pu=new URL(o.url);
        //youtube subtitles
        if(pu.hostname=='www.youtube.com' && pu.pathname=="/api/timedtext") {
                const pa=new URLSearchParams(pu.search);
                let vidid=pa.get('v');
                if(vidid)
                    message = { type: "yt-subs", req:o, v:vidid };
        }
        // else if, future needs go here

        if(message) {
            // Send to all tabs
            chrome.tabs.query({}, (tabs) => {
                for (const tab of tabs) {
                    if (tab.id >= 0) {
                        chrome.tabs.sendMessage(tab.id, message, () => {
                            // Ignore errors for tabs without the content script
                            if (chrome.runtime.lastError) {
                                // Optional: console.log("Error sending to tab", tab.id);
                            } 
                        });
                    }
                }
            });
        }
    },
    { urls: ["<all_urls>"] }
);

/* Requests to the shse server on behalf of the content script.

   js/shseContentScript.js sends {type:'shse-post', url, data} and gets back
   {ok:true, data:<the server's json reply>} or {ok:false, error, network}.
   `network' is true when the server could not be reached at all, as opposed
   to answering with an error.  See shse_send() there for why the content
   script does not make the request itself (Chrome's Local Network Access
   prompt on every site when the server is on this machine or the local
   network).

   Only the server named in the extension's settings is ever contacted: the
   url must be under https://<server>/apps/shse/.

   The request is tried in up to two ways:

   1. From here.  In Chrome this is a service worker, which has no window.
      Chrome will not use a certificate exception the user accepted ("proceed
      to localhost (unsafe)") for a request that has no window, so with a
      self signed certificate this fails with "Failed to fetch".
   2. From a hidden extension page (offscreen.html, Chrome only), which does
      have a window and so gets the same treatment as the popup.

   If both fail the content script falls back to making the request from
   the page, as it always used to.  In Firefox this script is itself a page,
   so the first way is enough. */

// the form encoding the content script used to send; rejects with an Error
// whose .http is true when the server answered with an error status
function shse_post(url, data) {
    var body = new URLSearchParams(), d = data || {}, k;
    for (k in d)
        if (d[k] !== undefined && d[k] !== null)
            body.append(k, String(d[k]));

    return fetch(url, {method:'POST', body:body, credentials:'omit'}).then(function(r) {
        if (!r.ok) {
            var e = new Error('HTTP ' + r.status);
            e.http = true;
            throw e;
        }
        return r.json();
    });
}

var shse_offscreen = null;        // promise for the hidden page, once asked for
var shse_prefer_offscreen = false; // set when the direct way has failed and the hidden page worked

function shse_ensure_offscreen() {
    if (!chrome.offscreen)
        return Promise.reject(new Error('no hidden page available'));
    if (!shse_offscreen)
        shse_offscreen = chrome.offscreen.hasDocument().then(function(has) {
            if (has) return;
            return chrome.offscreen.createDocument({
                url: 'offscreen.html',
                reasons: ['DOM_PARSER'],
                justification: 'Send pages to the user\'s own search server when it uses a self signed certificate, which the background service worker cannot connect to.'
            });
        }).catch(function(e) {
            shse_offscreen = null;   // try again next time
            throw e;
        });
    return shse_offscreen;
}

function shse_post_offscreen(url, data) {
    return shse_ensure_offscreen().then(function() {
        return chrome.runtime.sendMessage({type:'shse-post-offscreen', url:url, data:data});
    }).then(function(resp) {
        if (!resp) throw new Error('no answer from the hidden page');
        if (!resp.ok) {
            var e = new Error(resp.error || 'unknown error');
            e.http = !resp.network;
            throw e;
        }
        return resp.data;
    });
}

chrome.runtime.onMessage.addListener(function(msg, sender, sendResponse) {
    if (!msg || msg.type !== 'shse-post')
        return;   // not for this listener

    chrome.storage.local.get(['server'], function(st) {
        var base = (st && st.server) ? 'https://' + st.server + '/apps/shse/' : null;

        if (!base || String(msg.url).indexOf(base) !== 0) {
            console.error('[shse] refused: ' + msg.url + ' is not under the configured server (' + base + ')');
            sendResponse({ok:false, error:'not the configured server: asked for ' + msg.url + ', settings say ' + base});
            return;
        }

        var attempt;
        if (shse_prefer_offscreen)
            attempt = shse_post_offscreen(msg.url, msg.data);
        else
            attempt = shse_post(msg.url, msg.data).catch(function(e) {
                // the server answered, or there is no second way: that is the result
                if (e.http || !chrome.offscreen) throw e;
                console.warn('[shse] request from the service worker failed (' + e.message + '); trying from the hidden page');
                return shse_post_offscreen(msg.url, msg.data).then(function(data) {
                    shse_prefer_offscreen = true;
                    return data;
                }, function(e2) {
                    if (e2.http) throw e2;
                    var both = new Error(e.message + '; from the hidden page: ' + e2.message);
                    throw both;
                });
            });

        attempt.then(function(data) {
            sendResponse({ok:true, data:data});
        }).catch(function(e) {
            // shown here, and passed back for the tooltip on the page
            console.error('[shse] request to ' + msg.url + ' failed:', e);
            sendResponse({ok:false, error:String(e && e.message ? e.message : e), network: !e.http});
        });
    });

    return true;   // the reply is sent later
});
