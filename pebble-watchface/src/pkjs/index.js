// The watch asks, every ten minutes and when it is put on, and what the Mac says goes to it. Nothing of
// the day is kept here.

var link = require('./shared/mac');

var mac = new link.Mac('face');

function refresh() {
  mac.request('GET', '/v1/wearable/day', null, function (status, day) {
    if (status === 401) return Pebble.sendAppMessage({ IsPaired: 0, Beats: '' });
    // Out of reach, the watch lets go of what it shows by itself.
    if (status !== 200 || !day) return;
    mac.moved(day.hosts);
    // Locked, there are no beats, and the ring goes.
    Pebble.sendAppMessage({ IsPaired: 1, Style: day.style || 0, Beats: day.beats || '' });
  });
}

Pebble.addEventListener('ready', refresh);
Pebble.addEventListener('appmessage', refresh);
Pebble.addEventListener('showConfiguration', function () { Pebble.openURL(link.page(mac.isPaired())); });
Pebble.addEventListener('webviewclosed', function (event) {
  if (event && event.response && event.response !== 'CANCELLED') mac.pair(event.response, refresh);
});
