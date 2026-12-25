/* A map page of a saved result (maps/routes.rb): the units, coloured by
 * gap status, with the wild occurrences and the bank accessions on top, over
 * the IGN's maps or OpenStreetMap. Everything is read from data.json and
 * units.png next to the page. Text from the data (GBIF records, labels) is
 * always set as text, never as HTML. */
(function () {
  'use strict';

  var match = location.pathname.match(/\/mcp\/maps\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/);
  if (!match) { fail('This address names no saved result.'); return; }
  var KEY = match[1];
  var BASE = '/mcp/maps/' + KEY + '/';

  // Status colours (ColorBrewer-like, readable for most colour-blind people
  // as light vs dark): gaps in three reds by their number of occurrences.
  var COLOURS = {
    gap: [[252, 174, 145], [239, 59, 44], [153, 0, 13]],
    covered: [35, 139, 69],
    banked_only: [33, 113, 181],
    with_points: [230, 85, 13],
    none: [189, 189, 189]
  };
  var STATUS_TEXT = {
    gap: 'Gap: wild occurrences, no accession',
    covered: 'Covered: wild occurrences and accessions',
    banked_only: 'Accessions, no recorded wild occurrence',
    with_points: 'Has points',
    none: 'No points',
    category: 'ELC category'
  };
  // Short names for the ELC variables (the full name is in the saved files).
  var SHORT_NAMES = {
    annual_mean_temperature: 'Mean temperature', annual_precipitation: 'Rain, year',
    warmest_quarter_precipitation: 'Rain, warmest quarter', elevation: 'Elevation', slope: 'Slope',
    silt: 'Silt, topsoil', sand: 'Sand, topsoil', available_water: 'Available water, topsoil'
  };
  var BASIS = {
    HUMAN_OBSERVATION: 'human observation', PRESERVED_SPECIMEN: 'preserved specimen',
    LIVING_SPECIMEN: 'living specimen', MATERIAL_SAMPLE: 'material sample', MACHINE_OBSERVATION: 'machine observation',
    OCCURRENCE: 'occurrence', OBSERVATION: 'observation', FOSSIL_SPECIMEN: 'fossil specimen'
  };

  var data, map, layersControl, units = {}, gapShade = {}, raster = null, overlay = null, highlighted = null;
  var opacity = 0.6;

  fetch(BASE + 'data.json').then(function (r) {
    if (!r.ok) return r.text().then(function (t) { throw new Error(t || ('HTTP ' + r.status)); });
    return r.json();
  }).then(start).catch(function (e) { fail('This map could not be made: ' + e.message); });

  // ---- small helpers ------------------------------------------------------------------------------

  function el(tag, attrs, children) {
    var node = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'text') node.textContent = attrs[k];
      else if (k === 'class') node.className = attrs[k];
      else node.setAttribute(k, attrs[k]);
    });
    (children || []).forEach(function (c) { if (c != null) node.appendChild(typeof c === 'string' ? document.createTextNode(c) : c); });
    return node;
  }
  function link(href, text) {
    return el('a', { href: href, target: '_blank', rel: 'noopener noreferrer', text: text });
  }
  function rgb(c) { return 'rgb(' + c.join(',') + ')'; }
  function fail(message) {
    var title = document.getElementById('title');
    title.textContent = 'No map';
    title.after(el('p', { class: 'error', text: message }));
  }
  function show(id) { document.getElementById(id).hidden = false; }
  function fixed(n, digits) { return Number(n).toFixed(digits); }
  function plural(n, one, many) { return n + ' ' + (n === 1 ? one : many); }

  // ---- start ------------------------------------------------------------------------------------

  function start(d) {
    data = d;
    document.title = d.title + ' · Germplasm.NET map';
    document.getElementById('title').textContent = d.title;
    document.getElementById('subtitle').textContent = 'Units: ' + (d.layer && d.layer.title || 'unknown map');
    d.units.forEach(function (u) { units[u.unit] = u; });
    shadeGaps();

    map = L.map('map', { preferCanvas: true, zoomControl: true });
    var bases = baseLayers();
    var inSpain = spanish(d);
    (inSpain ? bases['Map (IGN)'] : bases.OpenStreetMap).addTo(map);
    var overlays = {};
    if (inSpain) overlays['Place names on photos (IGN)'] = labelsLayer();

    var area = studyArea();
    if (area) overlays['Study area (where occurrences were searched)'] = area;

    var groups = pointLayers();
    Object.keys(groups).forEach(function (name) { groups[name].addTo(map); overlays[name] = groups[name]; });
    layersControl = L.control.layers(inSpain ? bases : { OpenStreetMap: bases.OpenStreetMap }, overlays,
      { collapsed: window.innerWidth < 700, position: 'bottomright' }).addTo(map);
    L.control.scale({ imperial: false }).addTo(map);
    locateButton().addTo(map);

    fitAll();
    if (d.raster) loadRaster(d.raster); else gapLabels();
    map.on('click', clickedMap);

    summary();
    legend();
    gapList();
    otherUnits();
    fieldLinks();
    notes();
    files();
    panelToggle();
  }

  function spanish(d) {
    var pts = allPoints();
    var b = d.raster ? d.raster.bounds : null;
    var lat = b ? (b[0][0] + b[1][0]) / 2 : pts.length ? pts[0].lat : 0;
    var lon = b ? (b[0][1] + b[1][1]) / 2 : pts.length ? pts[0].lon : 0;
    return lat > 27 && lat < 44.5 && lon > -19 && lon < 5;
  }

  function allPoints() {
    var out = [];
    Object.keys(data.points || {}).forEach(function (k) { out = out.concat(data.points[k]); });
    return out;
  }

  // The study area: the wild occurrences (accessions can be anywhere the banks hold the species).
  function fitAll() {
    var occ = (data.points && data.points.occurrences) || [];
    var pts = occ.length ? occ : allPoints();
    if (pts.length) map.fitBounds(L.latLngBounds(pts.map(function (p) { return [p.lat, p.lon]; })).pad(0.05));
    else if (data.raster) map.fitBounds(data.raster.bounds);
    else map.setView([40, -3.7], 6);
  }

  // ---- background maps --------------------------------------------------------------------------

  function wmts(service, layer, format, options) {
    return L.tileLayer('https://www.ign.es/wmts/' + service + '?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=' + layer +
      '&STYLE=default&TILEMATRIXSET=GoogleMapsCompatible&TILEMATRIX={z}&TILEROW={y}&TILECOL={x}&FORMAT=' + format,
      Object.assign({ attribution: '© <a href="https://www.ign.es">IGN-CNIG</a>, CC BY 4.0 scne.es', maxZoom: 19 }, options || {}));
  }

  function baseLayers() {
    return {
      'Map (IGN)': wmts('ign-base', 'IGNBaseTodo', 'image/jpeg', { maxNativeZoom: 17 }),
      'Aerial photos (IGN PNOA)': wmts('pnoa-ma', 'OI.OrthoimageCoverage', 'image/jpeg', { maxNativeZoom: 19 }),
      OpenStreetMap: L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors', maxZoom: 19
      })
    };
  }

  function labelsLayer() {
    return wmts('ign-base', 'IGNBaseOrto', 'image/png', { maxNativeZoom: 17, pane: 'overlayPane' });
  }

  // ---- units ------------------------------------------------------------------------------------

  // Gaps in three shades: the third with the most occurrences darkest.
  function shadeGaps() {
    var gaps = data.units.filter(function (u) { return u.status === 'gap'; })
      .sort(function (a, b) { return b.occurrences - a.occurrences; });
    gaps.forEach(function (u, i) { gapShade[u.unit] = Math.min(2, Math.floor(3 * i / Math.max(gaps.length, 1))); });
    gaps.forEach(function (u) { gapShade[u.unit] = 2 - gapShade[u.unit]; });
  }

  function statusOf(code) {
    var u = units[code];
    if (u) return u.status;
    return data.kind === 'elc_map' ? 'category' : 'none';
  }

  function colourOf(code) {
    var status = statusOf(code);
    if (status === 'gap') return COLOURS.gap[gapShade[code] || 0];
    if (status === 'category') return categoryColour(code);
    return COLOURS[status] || COLOURS.none;
  }

  // A distinct, stable colour per ELC category (golden-angle hues).
  function categoryColour(code) {
    var h = (Number(code) * 137.508) % 360, s = 0.55, l = 0.55;
    var k = function (n) { return (n + h / 30) % 12; };
    var a = s * Math.min(l, 1 - l);
    var f = function (n) { return Math.round(255 * (l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1))))); };
    return [f(0), f(8), f(4)];
  }

  function unitLabel(code) {
    var u = units[code];
    if (u && u.label) return u.label;
    var c = data.raster && data.raster.categories && data.raster.categories[code];
    return c ? c.label : String(code);
  }

  // The picture of the units: its pixels carry categories (red * 256 + green);
  // this colours them, and reads a clicked cell's category from them.
  function loadRaster(info) {
    var img = new Image();
    img.onload = function () {
      var canvas = document.createElement('canvas');
      canvas.width = img.naturalWidth; canvas.height = img.naturalHeight;
      var ctx = canvas.getContext('2d', { willReadFrequently: true });
      ctx.drawImage(img, 0, 0);
      var px = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
      var codes = new Uint16Array(canvas.width * canvas.height);
      for (var i = 0, j = 0; i < codes.length; i++, j += 4) codes[i] = px[j + 3] ? px[j] * 256 + px[j + 1] : 0;
      raster = { codes: codes, width: canvas.width, height: canvas.height, bounds: info.bounds,
        top: merc(info.bounds[1][0]), bottom: merc(info.bounds[0][0]) };
      drawUnits();
      gapLabels();
    };
    img.onerror = function () {
      var p = document.getElementById('subtitle');
      p.after(el('p', { class: 'error', text: 'The units could not be drawn (the ELC map could not be read); the points are shown.' }));
      gapLabels();
    };
    img.src = BASE + info.png;
  }

  function merc(lat) { return Math.log(Math.tan(Math.PI / 4 + lat * Math.PI / 360)); }

  function drawUnits() {
    var canvas = document.createElement('canvas');
    canvas.width = raster.width; canvas.height = raster.height;
    var ctx = canvas.getContext('2d');
    var out = ctx.createImageData(raster.width, raster.height);
    var cache = {};
    for (var i = 0, j = 0; i < raster.codes.length; i++, j += 4) {
      var code = raster.codes[i];
      if (!code) continue;
      var c = cache[code] || (cache[code] = colourOf(code));
      var faded = highlighted !== null && code !== highlighted;
      out.data[j] = c[0]; out.data[j + 1] = c[1]; out.data[j + 2] = c[2];
      out.data[j + 3] = faded ? 25 : (statusOf(code) === 'none' && highlighted === null ? 110 : 255);
    }
    ctx.putImageData(out, 0, 0);
    canvas.toBlob(function (blob) {
      var url = URL.createObjectURL(blob);
      if (overlay) {
        var old = overlay._url;
        overlay.setUrl(url);
        URL.revokeObjectURL(old);
      } else {
        overlay = L.imageOverlay(url, raster.bounds, { opacity: opacity, className: 'units-layer' }).addTo(map);
        overlay.bringToBack();
        layersControl.addOverlay(overlay, data.kind === 'elc_map' ? 'ELC categories' : 'Units (' + (data.layer.unit_kind || 'units') + ')');
      }
    });
  }

  function codeAt(latlng) {
    if (!raster) return 0;
    var b = raster.bounds;
    var x = Math.floor((latlng.lng - b[0][1]) / (b[1][1] - b[0][1]) * raster.width);
    var y = Math.floor((raster.top - merc(latlng.lat)) / (raster.top - raster.bottom) * raster.height);
    if (x < 0 || y < 0 || x >= raster.width || y >= raster.height) return 0;
    return raster.codes[y * raster.width + x];
  }

  // The cells of one unit, as map bounds (to zoom to it).
  function unitBounds(code) {
    if (!raster) return null;
    var minX = Infinity, minY = Infinity, maxX = -1, maxY = -1;
    for (var y = 0; y < raster.height; y++) {
      for (var x = 0; x < raster.width; x++) {
        if (raster.codes[y * raster.width + x] !== code) continue;
        if (x < minX) minX = x; if (x > maxX) maxX = x; if (y < minY) minY = y; if (y > maxY) maxY = y;
      }
    }
    if (maxX < 0) return null;
    var b = raster.bounds, lon = function (x) { return b[0][1] + x / raster.width * (b[1][1] - b[0][1]); };
    var lat = function (y) { var m = raster.top - y / raster.height * (raster.top - raster.bottom); return Math.atan(Math.sinh(m)) * 180 / Math.PI; };
    return L.latLngBounds([lat(maxY + 1), lon(minX)], [lat(minY), lon(maxX + 1)]);
  }

  function highlight(code) {
    highlighted = (highlighted === code) ? null : code;
    document.querySelectorAll('#gaps li, #units li').forEach(function (li) {
      li.classList.toggle('active', highlighted !== null && li.dataset.unit === String(highlighted));
    });
    if (raster) drawUnits();
    if (highlighted === null) { fitAll(); return; }
    // Where the unit's points are (its cells may spread far beyond the study area).
    var pts = allPoints().filter(function (p) { return p.units.indexOf(String(code)) >= 0; });
    var bounds = pts.length ? L.latLngBounds(pts.map(function (p) { return [p.lat, p.lon]; })) : unitBounds(code);
    if (bounds) map.fitBounds(bounds.pad(0.15), { maxZoom: 13 });
  }

  // The ten largest gaps, numbered, each on its representative occurrence
  // (the one nearest the mean position of the gap's occurrences).
  function gapLabels() {
    var gaps = data.units.filter(function (u) { return u.gap && u.representative && u.gap <= 10; });
    if (!gaps.length) return;
    var group = L.layerGroup(gaps.map(function (u) {
      var icon = L.divIcon({ className: 'gap-label', html: '', iconSize: [24, 24] });
      var r = u.representative;
      var m = L.marker([r.latitude, r.longitude], { icon: icon, keyboard: true, zIndexOffset: 1000,
        title: 'Gap ' + u.gap + ': ' + u.label + ' (on GBIF occurrence ' + r.id + ')' });
      m.on('add', function () { if (m._icon) m._icon.textContent = String(u.gap); });
      m.on('click', function () { highlight(Number(u.unit)); });
      return m;
    })).addTo(map);
    layersControl.addOverlay(group, 'Gap numbers (ten largest)');
  }

  // The area where the wild occurrences were searched: outlined, and the
  // rest of the map faded (a unit's status says nothing about places nobody
  // searched).
  function studyArea() {
    var area = data.study_area;
    if (!area || !area.parts || !area.parts.length) return null;
    var rings = [];
    area.parts.forEach(function (part) { part.rings.forEach(function (r) { rings.push(r); }); });
    var world = [[-89, -179.9], [-89, 179.9], [89, 179.9], [89, -179.9]];
    var mask = L.polygon([world].concat(rings), { stroke: false, fillColor: '#ffffff', fillOpacity: 0.55, interactive: false });
    var lines = area.parts.map(function (part) {
      return L.polygon(part.rings, { color: '#24292f', weight: 1.5, dashArray: '6 4', fill: false, interactive: false })
        .bindTooltip(part.name || '', { sticky: true });
    });
    var group = L.layerGroup([mask].concat(lines)).addTo(map);
    return group;
  }

  // ---- points -----------------------------------------------------------------------------------

  function pointStatus(p) {
    var best = 'none';
    p.units.forEach(function (u) {
      var s = statusOf(u);
      if (s === 'gap') best = 'gap';
      else if (s === 'covered' && best !== 'gap') best = 'covered';
      else if (best === 'none') best = s;
    });
    return p.units.length ? best : 'nounit';
  }

  function pointLayers() {
    var groups = {};
    var occ = (data.points && data.points.occurrences) || [];
    var acc = (data.points && data.points.accessions) || [];
    map.createPane('accessions').style.zIndex = 450;
    if (occ.length) {
      var inUnit = occ.filter(function (p) { return p.units.length; });
      var noUnit = occ.filter(function (p) { return !p.units.length; });
      groups['Wild occurrences (GBIF), ' + inUnit.length] = L.layerGroup(inUnit.map(occurrenceMarker));
      if (noUnit.length) groups['Wild occurrences in no unit, ' + noUnit.length] = L.layerGroup(noUnit.map(occurrenceMarker));
    }
    if (acc.length) groups['Bank accessions, ' + acc.length] = L.layerGroup(acc.map(accessionMarker));
    return groups;
  }

  function occurrenceMarker(p) {
    var status = pointStatus(p);
    var fill = status === 'gap' ? '#7f0000' : status === 'covered' ? '#00441b' : status === 'nounit' ? '#ffffff' : '#525252';
    var m = L.circleMarker([p.lat, p.lon], { radius: 3.5, color: status === 'nounit' ? '#525252' : '#ffffff', weight: 1,
      fillColor: fill, fillOpacity: 0.9, bubblingMouseEvents: false });
    var circle = null;
    m.bindPopup(function () { return occurrencePopup(p); });
    m.on('popupopen', function () {
      var r = Number(p.coordinate_uncertainty_m);
      if (r > 0) circle = L.circle([p.lat, p.lon], { radius: r, color: '#7f0000', weight: 1, dashArray: '4 4', fill: false, interactive: false }).addTo(map);
    });
    m.on('popupclose', function () { if (circle) { map.removeLayer(circle); circle = null; } });
    return m;
  }

  function accessionMarker(p) {
    var m = L.circleMarker([p.lat, p.lon], { radius: 7, color: '#ffffff', weight: 2, fillColor: '#08519c', fillOpacity: 1,
      pane: 'accessions', bubblingMouseEvents: false });
    m.bindPopup(function () { return accessionPopup(p); });
    return m;
  }

  function rows(pairs) {
    return el('table', { class: 'popup-table' }, pairs.filter(function (r) { return r[1] != null && r[1] !== ''; }).map(function (r) {
      return el('tr', {}, [el('td', { class: 'muted', text: r[0] }), el('td', {}, [typeof r[1] === 'string' ? r[1] : r[1]])]);
    }));
  }

  function unitRows(p) {
    if (!p.units.length) return [['Unit', 'none (no unit here; for an ELC map, a cell with a variable missing, e.g. a city)']];
    return p.units.map(function (u) { return ['Unit', unitLabel(u) + ' · ' + (STATUS_TEXT[statusOf(u)] || '')]; });
  }

  function occurrencePopup(p) {
    var unc = p.coordinate_uncertainty_m ? Math.round(Number(p.coordinate_uncertainty_m)) + ' m (dashed circle)' : 'not given';
    return el('div', {}, [
      el('div', { class: 'popup-title' }, ['Wild occurrence · ', link('https://www.gbif.org/occurrence/' + encodeURIComponent(p.id), 'GBIF ' + p.id)]),
      rows([['Year', p.year || ''], ['Basis', BASIS[p.basis_of_record] || p.basis_of_record || ''], ['Uncertainty', unc]].concat(unitRows(p))),
      placeLinks(p.lat, p.lon)
    ]);
  }

  function accessionPopup(p) {
    return el('div', {}, [
      el('div', { class: 'popup-title', text: 'Bank accession ' + p.id + (p.bank ? ' (' + p.bank + ')' : '') }),
      rows([['As written', p.as_written || ''], ['Read as', p.coordinate_format || '']].concat(unitRows(p))),
      placeLinks(p.lat, p.lon)
    ]);
  }

  // Coordinates, and ways to get there.
  function placeLinks(lat, lon) {
    var where = fixed(lat, 5) + ', ' + fixed(lon, 5);
    var copy = el('a', { href: '#', text: 'copy' });
    copy.addEventListener('click', function (e) {
      e.preventDefault();
      if (navigator.clipboard) navigator.clipboard.writeText(where).then(function () { copy.textContent = 'copied'; });
    });
    return el('div', { class: 'popup-links' }, [
      el('div', {}, [el('span', { text: where + ' ' }), copy]),
      el('div', {}, [
        link('https://www.google.com/maps/dir/?api=1&destination=' + lat + ',' + lon, 'Directions'),
        link('https://www.openstreetmap.org/?mlat=' + lat + '&mlon=' + lon + '#map=16/' + lat + '/' + lon, 'OpenStreetMap'),
        el('a', { href: 'geo:' + lat + ',' + lon, text: 'Maps app' })
      ])
    ]);
  }

  // ---- a click on the map: what is here ---------------------------------------------------------

  function clickedMap(e) {
    var code = codeAt(e.latlng);
    var content = [];
    if (raster) {
      if (code) {
        var u = units[code] || {};
        content.push(el('div', { class: 'popup-title', text: unitLabel(code) }));
        var pairs = [['Status', STATUS_TEXT[statusOf(code)] || '']];
        if (u.gap) pairs.push(['Gap', 'number ' + u.gap + ' of ' + countGaps()]);
        if (u.occurrences != null) pairs.push(['Occurrences', String(u.occurrences)]);
        if (u.accessions != null) pairs.push(['Accessions', String(u.accessions)]);
        content.push(rows(pairs));
        content.push(means(code));
      } else {
        content.push(el('div', { class: 'popup-title', text: 'No category here' }));
        content.push(el('div', { class: 'muted', text: 'Outside the map, or a cell with a variable missing (SoilGrids maps no soil under cities).' }));
      }
    }
    content.push(placeLinks(e.latlng.lat, e.latlng.lng));
    var popup = L.popup({ maxHeight: 320, autoPanPaddingTopLeft: [20, 20], autoPanPaddingBottomRight: [20, 20] })
      .setLatLng(e.latlng).setContent(el('div', {}, content)).openOn(map);
    // Opening the details makes the popup taller: move the map so it still fits.
    var details = popup.getElement() && popup.getElement().querySelector('details');
    if (details) details.addEventListener('toggle', function () { popup.update(); });
  }

  function countGaps() { return data.units.filter(function (u) { return u.status === 'gap'; }).length; }

  // What a category's cells are like: each variable's mean, and its range.
  function means(code) {
    var c = data.raster && data.raster.categories && data.raster.categories[code];
    if (!c || !c.values) return null;
    var vars = data.raster.variables || {};
    var pairs = Object.keys(c.values).filter(function (k) { return k !== 'latitude' && k !== 'longitude'; }).map(function (k) {
      var v = vars[k] || {}, x = c.values[k];
      var name = SHORT_NAMES[k] || (v.label || k).replace(/,? ?\(.*\)$/, '').replace(/[,:].*$/, '');
      var unit = v.unit ? ' ' + v.unit.replace('degrees C', '°C').replace('degrees', '°').replace('10^-3 cm3/cm3', '‰ by volume') : '';
      var r = function (n) { return Math.round(n * 10) / 10; };
      var range = x.min != null && x.max != null ? ' (' + r(x.min) + ' to ' + r(x.max) + ')' : '';
      return [name, r(x.mean) + unit + range];
    });
    return el('details', {}, [el('summary', { text: 'What this category is like: mean (range)' }), rows(pairs)]);
  }

  // ---- the panel --------------------------------------------------------------------------------

  function summary() {
    var s = data.summary || {}, box = document.getElementById('summary');
    if (data.kind === 'unit_coverage') {
      box.appendChild(el('p', {}, [el('span', { class: 'big', text: (s.coverage_percent != null ? s.coverage_percent : '?') + '%' }),
        ' of the ' + plural(s.occurrence_units, 'unit', 'units') + ' with wild occurrences hold an accession.']));
      box.appendChild(el('p', { text: plural(s.gap_units, 'gap', 'gaps') + ', ' + plural(s.covered_units, 'unit', 'units') + ' covered; ' +
        plural(s.occurrence_points, 'wild occurrence', 'wild occurrences') + ' placed (' + s.occurrence_points_in_no_unit + ' in no unit), ' +
        plural(s.accession_points, 'accession', 'accessions') + '.' }));
    } else if (data.kind === 'assign_units') {
      box.appendChild(el('p', { text: plural(data.units.length, 'unit has', 'units have') + ' points.' }));
    } else {
      box.appendChild(el('p', { text: plural(data.units.length, 'category', 'categories') + '. Click a cell to see what it is like.' }));
    }
  }

  function legend() {
    var box = document.getElementById('legend');
    var row = function (swatch, text) { box.appendChild(el('div', { class: 'legend-row' }, [swatch, el('span', { text: text })])); };
    var sw = function (c) { var s = el('span', { class: 'swatch' }); s.style.background = rgb(c); return s; };
    var dot = function (fill, stroke) { var s = el('span', { class: 'dot' }); s.style.background = fill; s.style.borderColor = stroke; return s; };
    if (data.raster) {
      if (data.kind === 'unit_coverage') {
        row(sw(COLOURS.gap[2]), 'Gap, most occurrences');
        row(sw(COLOURS.gap[1]), 'Gap');
        row(sw(COLOURS.gap[0]), 'Gap, fewest occurrences');
        row(sw(COLOURS.covered), STATUS_TEXT.covered);
        if (data.units.some(function (u) { return u.status === 'banked_only'; })) row(sw(COLOURS.banked_only), STATUS_TEXT.banked_only);
        row(sw(COLOURS.none), 'No points in this unit');
      } else if (data.kind === 'assign_units') {
        row(sw(COLOURS.with_points), STATUS_TEXT.with_points);
        row(sw(COLOURS.none), STATUS_TEXT.none);
      } else {
        box.appendChild(el('p', { class: 'muted', text: 'Each ELC category has its own colour; click a cell for its label.' }));
      }
    }
    if (data.points && data.points.occurrences) {
      row(dot('#7f0000', '#fff'), 'Wild occurrence in a gap');
      if (data.kind === 'unit_coverage') row(dot('#00441b', '#fff'), 'Wild occurrence in a covered unit');
      row(dot('#fff', '#525252'), 'Wild occurrence in no unit');
    }
    if (data.points && data.points.accessions) row(dot('#08519c', '#fff'), 'Bank accession');
    if (data.study_area) {
      var line = el('span', { class: 'swatch' }); line.style.background = '#fff'; line.style.border = '2px dashed #24292f';
      row(line, 'Where the wild occurrences were searched (faded outside)');
    }
    show('legend-section');
    document.getElementById('opacity').addEventListener('input', function (e) {
      opacity = e.target.value / 100;
      if (overlay) overlay.setOpacity(opacity);
    });
  }

  function unitItem(u, badge, count) {
    var li = el('li', { tabindex: '0' }, [badge, el('span', { text: u.label || u.unit }), el('span', { class: 'count', text: count })]);
    li.dataset.unit = String(u.unit);
    var go = function () { highlight(Number(u.unit)); if (window.innerWidth < 700) window.scrollTo(0, 0); };
    li.addEventListener('click', go);
    li.addEventListener('keydown', function (e) { if (e.key === 'Enter') go(); });
    return li;
  }

  function gapList() {
    var gaps = data.units.filter(function (u) { return u.status === 'gap'; }).sort(function (a, b) { return a.gap - b.gap; });
    if (!gaps.length) return;
    var list = document.getElementById('gaps');
    gaps.forEach(function (u) {
      var badge = el('span', { class: 'rank', text: String(u.gap) });
      badge.style.background = rgb(COLOURS.gap[gapShade[u.unit] || 0]);
      if ((gapShade[u.unit] || 0) === 0) badge.style.color = '#4a0000';
      list.appendChild(unitItem(u, badge, plural(u.occurrences, 'occurrence', 'occurrences')));
    });
    show('gaps-section');
  }

  function otherUnits() {
    var others = data.units.filter(function (u) { return u.status !== 'gap'; });
    if (!others.length || data.kind === 'elc_map') return;
    document.getElementById('units-heading').textContent =
      data.kind === 'unit_coverage' ? 'Covered and banked-only units (' + others.length + ')' : 'Units with points (' + others.length + ')';
    var list = document.getElementById('units');
    others.forEach(function (u) {
      var badge = el('span', { class: 'swatch' });
      badge.style.background = rgb(colourOf(u.unit));
      var parts = [];
      if (u.occurrences) parts.push(plural(u.occurrences, 'occ.', 'occ.'));
      if (u.accessions) parts.push(plural(u.accessions, 'acc.', 'acc.'));
      list.appendChild(unitItem(u, badge, parts.join(', ')));
    });
    show('units-section');
  }

  function fieldLinks() {
    if (!Object.keys(data.points || {}).length) return;
    document.getElementById('gpx').href = BASE + 'field.gpx';
    document.getElementById('kml').href = BASE + 'field.kml';
    show('field-section');
  }

  function notes() {
    if (!data.notes || !data.notes.length) return;
    var list = document.getElementById('notes');
    data.notes.forEach(function (n) { list.appendChild(el('li', { text: n })); });
    show('notes-section');
  }

  function files() {
    var box = document.getElementById('files'), byStep = {}, order = [];
    data.files.forEach(function (f) {
      if (!byStep[f.step]) { byStep[f.step] = []; order.push(f.step); }
      byStep[f.step].push(f);
    });
    if (data.study_area && data.study_area.source) {
      var src = data.study_area.source;
      byStep['Study area outline'] = [{ url: src.file, label: src.title + ' (' + (src.publisher || '') + ')' }];
      if (src.license) byStep['Study area outline'].push({ url: src.license, label: 'Licence' });
      order.push('Study area outline');
    }
    order.forEach(function (step) {
      box.appendChild(el('div', { class: 'files-step', text: step }));
      box.appendChild(el('ul', {}, byStep[step].map(function (f) { return el('li', {}, [link(f.url, f.label)]); })));
    });
    show('files-section');
  }

  function panelToggle() {
    var button = document.getElementById('panel-toggle'), panel = document.getElementById('panel');
    button.addEventListener('click', function () {
      var folded = panel.classList.toggle('folded');
      button.textContent = folded ? 'Show details' : 'Hide details';
      button.setAttribute('aria-expanded', String(!folded));
      setTimeout(function () { map.invalidateSize(); }, 50);
    });
  }

  // "Where am I?", for the field.
  function locateButton() {
    var Control = L.Control.extend({
      options: { position: 'topleft' },
      onAdd: function () {
        var b = el('button', { class: 'map-button', type: 'button', title: 'Show where I am', text: 'Where am I?' });
        L.DomEvent.disableClickPropagation(b);
        var me = null;
        b.addEventListener('click', function () { map.locate({ setView: true, maxZoom: 14 }); });
        map.on('locationfound', function (e) {
          if (me) map.removeLayer(me);
          me = L.circle(e.latlng, { radius: e.accuracy, color: '#0969da', weight: 2, fillOpacity: 0.15 }).addTo(map);
        });
        map.on('locationerror', function (e) { b.textContent = 'Location unavailable'; b.title = e.message; });
        return b;
      }
    });
    return new Control();
  }
})();
