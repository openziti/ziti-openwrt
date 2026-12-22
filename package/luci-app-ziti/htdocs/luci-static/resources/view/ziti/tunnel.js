// SPDX-License-Identifier: Apache-2.0
'use strict';
'require view';
'require rpc';
'require ui';
'require zitibuild';

var DOC_URL = 'https://openziti.io/ziti-openwrt/';
var UI_BUILD = zitibuild.BUILD;

var callGet = rpc.declare({
	object: 'ziti', method: 'get_tunnel_mode', expect: { }
});
var callList = rpc.declare({
	object: 'ziti', method: 'list_identities', expect: { }
});
var callSet = rpc.declare({
	object: 'ziti', method: 'set_tunnel_mode',
	params: [ 'mode', 'full_identity', 'split_identity' ], expect: { }
});

return view.extend({
	handleSave: null,
	handleSaveApply: null,
	handleReset: null,

	load: function () {
		return Promise.all([
			callGet().catch(function () { return {}; }),
			callList().catch(function () { return { identities: [] }; })
		]);
	},

	render: function (data) {
		var cur  = data[0] || {};
		var ids  = (data[1] && data[1].identities) || [];
		var mode = cur.mode || 'split';
		// The backend reports "full (fallen open)" when the guard's bypass is diverting traffic around a
		// tunnel that is still configured. That is still full mode as far as the toggle is concerned, so
		// the buttons compare against this and the fall-open is called out on its own line below.
		var baseMode = cur.fallen_open ? 'full' : mode;
		var haveIds = ids.length > 0;
		var activeNames = ids.filter(function (i) { return i.enabled; }).map(function (i) { return i.name; });

		function idSelect(current) {
			var sel = E('select', { 'class': 'cbi-input-select', 'style': 'min-width:16em' },
				[ E('option', { 'value': '' }, _('-- none --')) ]);
			ids.forEach(function (it) {
				sel.appendChild(E('option', { 'value': it.name }, it.name));
			});
			sel.value = current || '';
			return sel;
		}
		// Default the full-tunnel select to the active identity when unset, so the
		// dropdown reflects what is actually loaded rather than "-- none --".
		var fullSel  = idSelect(cur.full_identity  || activeNames[0] || '');
		var splitSel = idSelect(cur.split_identity || '');

		// Full and split must be different identities -- the switch enables one
		// identity file and disables the other, so the same file would disable
		// itself. If a pick collides, clear the other select and warn.
		function ensureDistinct(changed, other, otherLabel) {
			if (changed.value && changed.value === other.value) {
				ui.addNotification(null, E('p', {},
					_('Full and split must use different identities -- cleared the %s selection.').format(otherLabel)), 'warning');
				other.value = '';
				other.dispatchEvent(new Event('change'));
			}
		}
		fullSel.addEventListener('change',  function () { ensureDistinct(fullSel, splitSel, _('split-tunnel')); });
		splitSel.addEventListener('change', function () { ensureDistinct(splitSel, fullSel, _('full-tunnel')); });

		function apply(newMode) {
			var full  = fullSel.value  || '';
			var split = splitSel.value || '';
			if (newMode == 'full' && !full)
				return ui.addNotification(null, E('p', {}, _('Choose the full-tunnel identity first.')), 'warning');
			if (newMode == 'split' && !split)
				return ui.addNotification(null, E('p', {}, _('Choose the split-tunnel identity first.')), 'warning');
			if (full && split && full === split)
				return ui.addNotification(null, E('p', {}, _('Full and split must use different identities.')), 'warning');

			ui.showModal(_('Applying'), [ E('p', { 'class': 'spinning' },
				_('Switching to %s: restarting ziti-edge-tunnel and reloading the firewall...').format(newMode.toUpperCase())) ]);

			return callSet(newMode, full, split).then(function (res) {
				ui.hideModal();
				if (res && res.error)
					return ui.addNotification(null, E('p', {}, _('Failed: ') + (res.error.message || 'unknown')), 'danger');
				ui.addNotification(null, E('p', {}, _('Switched to %s. Reloading...').format(newMode.toUpperCase())), 'info');
				window.setTimeout(function () { location.reload(); }, 3000);
			}).catch(function (e) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, _('Error: ') + e.message), 'danger');
			});
		}

		// A mode button needs its OWN identity chosen to enable. Without it the
		// button goes grey with a hover tooltip explaining why (a real `disabled`
		// button would not show the tooltip on hover in most browsers, so it stays
		// hoverable and the click handler pops the same warning). It tracks its
		// select live, so picking an identity enables the button without a reload.
		var base = 'min-width:9em;margin-right:.5em';
		function modeBtn(m, label, sel) {
			var on = (baseMode == m);
			var btn = E('button', { 'click': ui.createHandlerFn(this, function () { return apply(m); }) }, label);
			function refresh() {
				if (on) {
					btn.disabled = true;
					btn.className = 'btn cbi-button cbi-button-positive';
					btn.style.cssText = base;
					btn.title = _('This is already the active mode.');
				} else if (!sel.value) {
					btn.disabled = false;   // stay hoverable so the tooltip shows
					btn.className = 'btn cbi-button';
					btn.style.cssText = base + ';opacity:.5;cursor:not-allowed';
					btn.title = _('Choose a %s-tunnel identity above first -- without one this cannot be enabled.').format(m);
				} else {
					btn.disabled = false;
					btn.className = 'btn cbi-button cbi-button-action';
					btn.style.cssText = base;
					btn.title = _('Switch to %s tunnel.').format(m);
				}
			}
			refresh();
			sel.addEventListener('change', refresh);
			return btn;
		}

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, [ _('OpenZiti Tunnel Mode'),
				E('small', { 'style': 'margin-left:.75em;color:#999;font-weight:normal' }, UI_BUILD) ]),
			E('div', { 'class': 'cbi-map-descr' }, [
				_('Route all client traffic home (full) or only chosen services (split). '),
				E('a', { 'href': DOC_URL, 'target': '_blank', 'rel': 'noreferrer' }, _('Documentation')),
				'.'
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('p', { 'style': 'font-size:1.1em' }, [
					_('Current mode: '),
					E('strong', { 'style': 'color:' + (baseMode == 'full' ? '#c44' : '#5aa726') }, baseMode.toUpperCase())
				]),
				cur.fallen_open ? E('p', { 'style': 'font-size:1.05em' }, [
					E('strong', { 'style': 'color:#b3261e' }, _('Fallen open: ')),
					_('the tunnel stopped carrying traffic, so the guard is routing clients straight out. The ' +
					  'intercept routes are still in place and the tunnel is retried in the background.')
				]) : '',
				E('p', {}, [ _('Loaded identity right now: '),
					E('strong', {}, activeNames.length ? activeNames.join(', ') : _('none')) ]),
				E('div', {}, [ modeBtn('full', _('Full tunnel'), fullSel), modeBtn('split', _('Split tunnel'), splitSel) ]),
				E('p', { 'class': 'cbi-section-descr' },
					_('The highlighted button is the active mode. Switching restarts ziti-edge-tunnel and reloads the firewall -- a brief blip for connected clients. Full removes direct LAN->WAN (fail-closed).'))
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Identities')),
				haveIds ? '' : E('div', { 'class': 'alert-message warning' },
					_('No identities enrolled. Enroll one on the Identities page first.')),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, _('Full-tunnel identity')),
					E('div', { 'class': 'cbi-value-field' }, [ fullSel ])
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, _('Split-tunnel identity')),
					E('div', { 'class': 'cbi-value-field' }, [ splitSel ])
				])
			])
		]);
	}
});
