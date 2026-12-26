use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use Test::Mojo;
use File::Temp qw(tempdir);
use Mojo::JSON qw(encode_json decode_json);

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::ShedItem;
use MagicMountain::Model::Season;

# ── The _self.actions contract (plan_test_bed_confidence.md item 2.1) ──
#
# Every JSON view-state response that carries _self.actions must emit the
# shape the clients actually consume. The wire contract, verified against
# all seven producers (Controller::{Account,Idle,Market,Prospecting,Pvp,
# Shed,Skills}), the renderer (templates/components/action_buttons.html.ep)
# and the JS consumer (public/js/game.js handleAction):
#
#   _self.actions  →  array of
#     { label => non-empty string,          # button text (raw HTML)
#       attrs => { hashref of HTML attrs }  # rendered verbatim by the template
#     }
#
# Attrs the clients rely on:
#   data-action-url  — the POST/DELETE target; JS ignores buttons without it
#   data-method      — HTTP method; JS defaults to POST when absent
#   data-<name>      — POST body params (camelCase dataset key → snake_case)
#   data-redirect    — JS navigates here after a successful action
#   disabled         — bare attribute (undef value) renders as disabled
#   id / class       — styling and template-side grouping hooks
#
# NOTE: ARCHITECTURE.md §6 describes a flat field set (url, method, data…)
# that matches neither the producers nor the template; that doc drift is
# being fixed separately. This file pins the real shape — including the
# negative assertion that actions do NOT carry top-level url/method keys.
#
# Nav is a SEPARATE contract (ARCHITECTURE.md §6 "Nav tab contract"): GET
# /nav carries no _self; tabs may carry action_url to auto-begin an
# activity. Both contracts are asserted here, kept distinct.
#
# State preconditions (pending_event choices, pending_counter) are seeded
# through the activity models' public accessors — the same pattern other
# web tests use — so the suite stays deterministic (events are suppressed
# in test mode unless MM_EVENTS is set, and no content file defines a
# choice event yet).

my %METHODS = map { $_ => 1 } qw(GET POST PUT PATCH DELETE);

# ── Shape validator ────────────────────────────────────────────────────
# Returns a list of contract violations for one action hashref. Empty
# list = valid.
sub _action_violations {
    my ($action, $where) = @_;
    my @errs;

    if (ref $action ne 'HASH') {
        return ("$where: action is " . (ref $action || 'scalar') . ", not a hashref");
    }

    # Required: label — non-empty string.
    if (!defined $action->{label} || ref $action->{label} || $action->{label} eq '') {
        push @errs, "$where: missing or empty 'label'";
    }

    # attrs: hashref of string-or-undef values (undef = bare attribute,
    # e.g. disabled). Every producer emits it; the template tolerates its
    # absence, but a client-consumable action without attrs is a defect.
    if (ref $action->{attrs} ne 'HASH') {
        push @errs, "$where: missing 'attrs' hashref";
        return @errs;
    }
    for my $k (sort keys %{ $action->{attrs} }) {
        my $v = $action->{attrs}{$k};
        next if !defined $v || !ref $v;
        push @errs, "$where: attrs.$k is " . ref($v) . ", expected string or undef";
    }

    # The flat form documented (wrongly) in ARCHITECTURE.md §6 is NOT the
    # contract: actions carry no top-level url/method/data keys.
    for my $banned (qw(url method data)) {
        push @errs, "$where: top-level '$banned' key — actions use attrs, not flat fields"
            if exists $action->{$banned};
    }

    my $attrs = $action->{attrs};

    # data-action-url: actionable buttons must carry it; when present it
    # must be an app-relative path (url_for output, proxy-prefix aware).
    if (exists $attrs->{'data-action-url'}) {
        my $u = $attrs->{'data-action-url'};
        push @errs, "$where: data-action-url is not a string" if defined $u && ref $u;
        push @errs, "$where: data-action-url '$u' is not an app-relative path"
            if defined $u && !ref $u && $u !~ m{^/};
    }

    # data-method: optional (JS defaults to POST) but when present must be
    # a real HTTP method.
    if (exists $attrs->{'data-method'}) {
        my $m = $attrs->{'data-method'};
        push @errs, "$where: data-method '$m' is not a known HTTP method"
            if !defined $m || !$METHODS{$m};
    }

    # data-redirect: optional; must be an app-relative path (JS assigns it
    # to window.location.href).
    if (exists $attrs->{'data-redirect'}) {
        my $r = $attrs->{'data-redirect'};
        push @errs, "$where: data-redirect '$r' is not an app-relative path"
            if defined $r && $r !~ m{^/};
    }

    return @errs;
}

sub _assert_actions_shape {
    my ($actions, $where) = @_;
    my @errs;
    if (ref $actions ne 'ARRAY') {
        return ("$where: _self.actions is " . (ref $actions || 'scalar') . ", not an array");
    }
    for my $i (0 .. $#$actions) {
        push @errs, _action_violations($actions->[$i], "$where/actions[$i]");
    }
    return @errs;
}

# ── World setup ────────────────────────────────────────────────────────
# Model-based fixture in a tempdir (AGENTS.md test conventions). Returns
# ($t, \%world); \%world carries model handles for preconditions.
sub setup_world {
    my (%opts) = @_;

    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;

    MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
        ->create(id => 's1', label => 'Test', status => 'active', day => 1, length => 30)->save;

    my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
    my $acct  = $accts->create(username => $opts{username} // 'player');
    $acct->save;

    my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
    my $char  = $chars->create(
        name              => $opts{username} // 'player',
        account_id        => $acct->getCol('id'),
        season_id         => 's1',
        score             => $opts{score}   // 0,
        scrap             => $opts{scrap}   // 0,
        action_points     => 20,
        action_points_max => 20,
        onboarding        => 15,    # all nav tabs visible
    );
    $char->save;

    my $shed = MagicMountain::Model::ShedItem->new(file => "$dataDir/shed.json");
    $shed->create(
        char_id => $char->getCol('id'), artifact_id => 'test_cog',
        original_value => 10, decayed_value => 10,
        condition      => 'fresh', days_in_shed => 0,
        instability    => 0, stage => 'stable', push_count => 0,
        has_evolved    => 0, behaviors => ['thermal'],
        estimated_value_min => 8, estimated_value_max => 12,
    )->save;

    # Rival ranked above the player with a syndicate lead — makes the
    # player pressable-faction-eligible and gives /pvp non-empty actions.
    if ($opts{rival}) {
        my $r_acct = $accts->create(username => 'rival');
        $r_acct->save;
        my $r_char = $chars->create(
            name          => 'rival',
            account_id    => $r_acct->getCol('id'),
            season_id     => 's1',
            score         => 100,
            scrap         => 0,
            faction_sales => { syndicate => 1 },
        );
        $r_char->save;
    }

    my $t = TestEnv->create_app;
    $t->post_ok('/sessions', json => { displayName => $opts{username} // 'player' })->status_is(200);

    return ($t, {
        chars => $chars,
        char  => $char,
        shed  => $shed,
    });
}

sub _char_row {
    my ($world) = @_;
    my ($c) = @{ $world->{chars}->find(sub { $_[0]->{name} eq 'player' }) };
    return $c;
}

sub _set_scrap {
    my ($world, $scrap) = @_;
    my $c = _char_row($world);
    $c->setCol('scrap', $scrap);
    $c->save;
}

# Seed a pending choice event on the live prospecting activity, shaped
# exactly as Service::RandomEvents::draw emits choice events (id, label,
# effects, result, attrs). The controller only requires attrs to exist —
# it overwrites data-action-url with the resolve URL.
sub _seed_prospecting_choice_event {
    my ($t, $world) = @_;
    my $char = _char_row($world);
    my $act  = $t->app->prospecting->get($char->getCol('pending_activity_id'));
    $act->setCol('pending_event', {
        pool     => 'prospecting',
        event_id => 'test_choice_event',
        text     => 'A fork in the seam.',
        day      => 1,
        choices  => [
            {
                id      => 'choice_a',
                label   => 'Dig deeper',
                effects => [],
                result  => 'You dig.',
                attrs   => {
                    'data-action-url' => '/prospecting/resolve_event',
                    'data-method'     => 'POST',
                    'data-choice-id'  => 'choice_a',
                    class             => 'mm-btn mm-btn-primary',
                },
            },
            {
                id      => 'choice_b',
                label   => 'Walk away',
                effects => [],
                result  => 'You leave.',
                attrs   => {
                    'data-action-url' => '/prospecting/resolve_event',
                    'data-method'     => 'POST',
                    'data-choice-id'  => 'choice_b',
                    class             => 'mm-btn mm-btn-primary',
                },
            },
        ],
    });
    $act->save;
}

# Seed a pending counter-offer on the live market activity's customer.
sub _seed_market_counter {
    my ($t, $world) = @_;
    my $char = _char_row($world);
    my $act  = $t->app->market->get($char->getCol('pending_activity_id'));
    my $c    = $act->customer;
    my ($item) = @{ $world->{shed}->find(sub { $_[0]->{char_id} eq $char->getCol('id') }) };
    $act->customer({ %$c, pending_counter => { value => 7, item_id => $item->getCol('id') } });
    $act->save;
}

sub _begin {
    my ($t, $route) = @_;
    my $csrf = $t->tx->res->json->{csrf_token} // '';
    $t->post_ok($route => { 'X-CSRF-Token' => $csrf })->status_is(200);
}

# ── idle ───────────────────────────────────────────────────────────────
subtest 'idle: _self.actions present (empty while idle)' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/idle')->status_is(200);
    my $json = $t->tx->res->json;
    ok(exists $json->{_self}, 'has _self');
    my @errs = _assert_actions_shape($json->{_self}{actions}, '/idle');
    is_deeply(\@errs, [], 'idle actions satisfy the contract');
    is_deeply($json->{_self}{actions}, [], 'no actions while idle');
};

# ── prospecting: scan state ────────────────────────────────────────────
subtest 'prospecting: Push/Stop actions carry the contract shape' => sub {
    my ($t, $world) = setup_world();
    _begin($t, '/prospecting/begin');
    $t->get_ok('/prospecting')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/prospecting');
    is_deeply(\@errs, [], 'prospecting actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 2, 'Push and Stop');
    my ($push) = grep { $_->{attrs}{id} eq 'btn-push' } @$actions;
    my ($stop) = grep { $_->{attrs}{id} eq 'btn-stop' } @$actions;
    ok($push, 'push action present');
    ok($stop, 'stop action present');
    is($push->{attrs}{'data-action-url'}, '/prospecting/push',  'push URL');
    is($stop->{attrs}{'data-action-url'}, '/prospecting/stop',  'stop URL');
    is($push->{attrs}{'data-method'}, 'POST', 'push method');
    is($stop->{attrs}{'data-method'}, 'POST', 'stop method');
};

# ── prospecting: event-choice state ────────────────────────────────────
# The choices ARE the actions in this state: each must render as a button
# posting to the resolve endpoint with its choice id.
subtest 'prospecting: event-choice actions carry the contract shape' => sub {
    my ($t, $world) = setup_world();
    _begin($t, '/prospecting/begin');
    _seed_prospecting_choice_event($t, $world);

    $t->get_ok('/prospecting')->status_is(200);
    my $json = $t->tx->res->json;
    my @errs = _assert_actions_shape($json->{_self}{actions}, '/prospecting event');
    is_deeply(\@errs, [], '_self.actions satisfy the contract in event state');
    is_deeply($json->{_self}{actions}, [], 'no standalone actions while an event is pending');

    my $choices = $json->{event}{choices};
    is(scalar @$choices, 2, 'two choices');
    my @cerrs;
    for my $choice (@$choices) {
        @cerrs = _action_violations($choice, 'choice');
        is_deeply(\@cerrs, [], "choice $choice->{id} satisfies the contract");
        next if @cerrs;
        is($choice->{attrs}{'data-action-url'}, '/prospecting/resolve_event',
            "choice $choice->{id} posts to the resolve endpoint");
        is($choice->{attrs}{'data-method'}, 'POST', "choice $choice->{id} method");
        ok(defined $choice->{attrs}{'data-choice-id'},
            "choice $choice->{id} carries its id as a data attribute");
    }
};

# ── market: negotiating state ──────────────────────────────────────────
subtest 'market: Send Away action carries the contract shape' => sub {
    my ($t, $world) = setup_world();
    _begin($t, '/market/begin');
    $t->get_ok('/market')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/market');
    is_deeply(\@errs, [], 'market actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 1, 'only Send Away while no counter is pending');
    is($actions->[0]{attrs}{id}, 'btn-send-away', 'send-away id');
    is($actions->[0]{attrs}{'data-action-url'}, '/market/send_away', 'send-away URL');
    is($actions->[0]{attrs}{'data-method'}, 'POST', 'send-away method');
};

# ── market: pending counter state ──────────────────────────────────────
subtest 'market: counter actions carry the contract shape' => sub {
    my ($t, $world) = setup_world();
    _begin($t, '/market/begin');
    _seed_market_counter($t, $world);

    $t->get_ok('/market')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/market counter');
    is_deeply(\@errs, [], 'market counter actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 3, 'Send Away + Accept Counter + Stand Pat');
    my %by_id = map { $_->{attrs}{id} => $_ } @$actions;
    ok($by_id{'btn-send-away'},      'send-away present');
    ok($by_id{'btn-accept-counter'}, 'accept-counter present');
    ok($by_id{'btn-stand-pat'},      'stand-pat present');
    is($by_id{'btn-accept-counter'}{attrs}{'data-action-url'}, '/market/accept_counter',
        'accept-counter URL');
    is($by_id{'btn-stand-pat'}{attrs}{'data-action-url'}, '/market/stand_pat',
        'stand-pat URL');
};

# ── shed ───────────────────────────────────────────────────────────────
# Shed items carry per-item action_url fields (a 2.2 concern); the
# _self.actions contract here is the always-empty array.
subtest 'shed: _self.actions present (item actions are per-item)' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/shed')->status_is(200);
    my $json = $t->tx->res->json;
    ok(exists $json->{_self}, 'has _self');
    my @errs = _assert_actions_shape($json->{_self}{actions}, '/shed');
    is_deeply(\@errs, [], 'shed actions satisfy the contract');
    is_deeply($json->{_self}{actions}, [], 'shed _self.actions is empty');
};

# ── skills: unaffordable ───────────────────────────────────────────────
# scrap=0 < every cost (100+): every upgrade action must carry the bare
# disabled attribute (undef value renders as a valueless HTML attribute).
subtest 'skills: unaffordable upgrades are disabled' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/skills')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/skills (scrap 0)');
    is_deeply(\@errs, [], 'skills actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 4, 'one upgrade action per skill');
    my %ids = map { $_->{attrs}{'data-skill-id'} => $_ } @$actions;
    is_deeply([sort keys %ids], [qw(prospecting selling smuggling upcycling)],
        'one action per skill id');
    for my $id (sort keys %ids) {
        my $a = $ids{$id};
        is($a->{attrs}{'data-action-url'}, '/skills/purchase', "$id: purchase URL");
        is($a->{attrs}{'data-method'}, 'POST', "$id: method");
        ok(exists $a->{attrs}{disabled}, "$id: disabled attribute present");
        ok(!defined $a->{attrs}{disabled}, "$id: disabled is a bare attribute");
    }
};

# ── skills: affordable ─────────────────────────────────────────────────
subtest 'skills: affordable upgrades are enabled' => sub {
    my ($t, $world) = setup_world();
    _set_scrap($world, 1000);
    $t->get_ok('/skills')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/skills (scrap 1000)');
    is_deeply(\@errs, [], 'skills actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 4, 'one upgrade action per skill');
    for my $a (@$actions) {
        ok(!exists $a->{attrs}{disabled},
            "$a->{attrs}{'data-skill-id'}: no disabled attribute when affordable");
    }
};

# ── account ────────────────────────────────────────────────────────────
subtest 'account: LOGOUT action carries the contract shape' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/account')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/account');
    is_deeply(\@errs, [], 'account actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 1, 'one action (LOGOUT)');
    my $a = $actions->[0];
    is($a->{label}, 'LOGOUT', 'label');
    is($a->{attrs}{id}, 'logout-btn', 'id');
    is($a->{attrs}{'data-action-url'}, '/sessions', 'logout URL');
    is($a->{attrs}{'data-method'}, 'DELETE', 'logout method');
    is($a->{attrs}{'data-redirect'}, '/game', 'logout redirects to /game');
};

sub _rival_id {
    my ($t) = @_;
    my ($r) = @{ $t->app->characters->find(sub { $_[0]->{name} eq 'rival' }) };
    return $r->getCol('id');
}

# ── pvp: unaffordable ──────────────────────────────────────────────────
# scrap=0 < every cost (30+): every pressure action must be disabled.
subtest 'pvp: unaffordable pressure actions are disabled' => sub {
    my ($t, $world) = setup_world(rival => 1);
    my $rival_id = _rival_id($t);
    $t->get_ok('/pvp')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/pvp (scrap 0)');
    is_deeply(\@errs, [], 'pvp actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 3, 'one action per pressure type');
    is_deeply([map { $_->{attrs}{'data-effect-type'} } @$actions],
        [qw(corner_market spoil_lead outbid)], 'effect types');
    for my $a (@$actions) {
        is($a->{attrs}{'data-action-url'}, '/pvp/apply', 'apply URL');
        is($a->{attrs}{'data-method'}, 'POST', 'method');
        is($a->{attrs}{'data-target-id'}, $rival_id, 'target is the rival');
        is($a->{attrs}{'data-faction-id'}, 'syndicate', 'faction is the rival lead');
        ok(exists $a->{attrs}{disabled}, 'disabled when unaffordable');
        # TODO(contract): Service::PvP emits attrs.confirm, but game.js
        # handleAction reads btn.dataset.confirm (i.e. data-confirm). The
        # confirm dialog therefore never fires — pinned here as producer
        # intent until the mismatch is resolved (see plan 2.1 findings).
        ok(defined $a->{attrs}{confirm} && length $a->{attrs}{confirm},
            'confirm text present');
    }
};

# ── pvp: affordable ────────────────────────────────────────────────────
subtest 'pvp: affordable pressure actions are enabled' => sub {
    my ($t, $world) = setup_world(rival => 1);
    _set_scrap($world, 100);
    $t->get_ok('/pvp')->status_is(200);
    my $actions = $t->tx->res->json->{_self}{actions};

    my @errs = _assert_actions_shape($actions, '/pvp (scrap 100)');
    is_deeply(\@errs, [], 'pvp actions satisfy the contract');
    return if @errs;

    is(scalar @$actions, 3, 'one action per pressure type');
    for my $a (@$actions) {
        ok(!exists $a->{attrs}{disabled},
            "$a->{attrs}{'data-effect-type'}: no disabled attribute when affordable");
    }
};

# ── nav: the separate tab contract ─────────────────────────────────────
# ARCHITECTURE.md §6: nav carries no _self; tabs may carry action_url to
# auto-begin an activity; navigation state is server-authoritative.
subtest 'nav: tabs contract, distinct from _self.actions' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/nav')->status_is(200);
    my $json = $t->tx->res->json;

    ok(!exists $json->{_self}, 'nav emits no _self (separate contract)');

    my $tabs = $json->{primary_tabs};
    is(ref $tabs, 'ARRAY', 'primary_tabs is an array');
    ok(scalar @$tabs >= 3, 'primary tabs present');
    for my $tab (@$tabs) {
        ok(defined $tab->{id}, 'tab has id');
        ok(defined $tab->{active}, 'tab has active');
    }

    # The two activity tabs are active (AP 20 ≥ begin costs; shed has an
    # item) with no activity in flight: each must advertise its
    # auto-begin URL.
    my %tab = map { $_->{id} => $_ } @$tabs;
    ok($tab{prospect}, 'prospect tab present');
    is($tab{prospect}{active}, 1, 'prospect tab active');
    is($tab{prospect}{action_url}, '/prospecting/begin', 'prospect auto-begin URL');
    ok($tab{bazaar}, 'bazaar tab present');
    is($tab{bazaar}{active}, 1, 'bazaar tab active');
    is($tab{bazaar}{action_url}, '/market/begin', 'bazaar auto-begin URL');

    # No other tab may carry action_url while idle (home/pawn/pvp/skills
    # have no begin activity to auto-start).
    my @idle_no_action = grep { $_->{id} !~ /^(?:prospect|bazaar)$/ } @$tabs;
    ok(scalar @idle_no_action, 'non-activity tabs present to check');
    for my $tab (@idle_no_action) {
        ok(!exists $tab->{action_url}, "tab $tab->{id} carries no action_url while idle");
    }

    # Secondary tabs: fragment tabs carry fragment_url; the mute toggle
    # carries action_url + method.
    my $secondary = $json->{secondary_tabs};
    is(ref $secondary, 'ARRAY', 'secondary_tabs is an array');
    my ($mute) = grep { $_->{id} eq 'mute' } @$secondary;
    ok($mute, 'mute tab present');
    is($mute->{action_url}, '/nav/toggle', 'mute action URL');
    is($mute->{method}, 'POST', 'mute method');
    for my $tab (@$secondary) {
        next if $tab->{type} eq 'toggle';
        ok(defined $tab->{fragment_url}, "tab $tab->{id} has fragment_url");
    }
};

# ── Validator is not vacuous ───────────────────────────────────────────
# Plan 2.1 done-when: "removing a required field fails the test." The
# generic validator runs against every action of every endpoint above;
# this subtest proves it actually rejects removals (mutation check on a
# JSON round-tripped copy of a real response).
subtest 'validator: removing a required field is caught' => sub {
    my ($t, $world) = setup_world();
    _begin($t, '/prospecting/begin');
    $t->get_ok('/prospecting')->status_is(200);
    my $actions = decode_json(encode_json($t->tx->res->json->{_self}{actions}));

    is_deeply([_assert_actions_shape($actions, 'baseline')], [], 'real actions pass');

    my $no_label = decode_json(encode_json($actions));
    delete $no_label->[0]{label};
    ok(scalar _assert_actions_shape($no_label, 'no-label'),
        'missing label is caught');

    my $no_attrs = decode_json(encode_json($actions));
    delete $no_attrs->[0]{attrs};
    ok(scalar _assert_actions_shape($no_attrs, 'no-attrs'),
        'missing attrs is caught');

    my $no_url = decode_json(encode_json($actions));
    delete $no_url->[0]{attrs}{'data-action-url'};
    is_deeply([_assert_actions_shape($no_url, 'no-url')], [],
        'a label-only action (no data-action-url) is contract-valid');

    my $bad_url = decode_json(encode_json($actions));
    $bad_url->[0]{attrs}{'data-action-url'} = 'prospecting/push';
    ok((grep { /not an app-relative path/ } _assert_actions_shape($bad_url, 'bad-url')),
        'relative (non-slash) action URL is caught');

    my $flat = decode_json(encode_json($actions));
    $flat->[0]{url} = '/prospecting/push';
    ok((grep { /top-level 'url'/ } _assert_actions_shape($flat, 'flat-form')),
        'flat-form url key is caught');
};

done_testing;