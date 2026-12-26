use Modern::Perl;
use Test::More;
use Test::Mojo;
use File::Temp qw(tempdir);
use File::Find;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;
use MagicMountain::Model::ShedItem;
use MagicMountain::Service::Market;

# ── Gameplay invariant suite (Layer 2 item 2.3) ─────────────────────
# One assertion per game-design law in ARCHITECTURE.md §7. Each subtest
# carries a comment linking it to the law it proves, so a rebalance can be
# triaged as "broke a law" (this file fails) vs "moved a number" (only
# economy/sim tests move).
#
# Consolidation note (plan 2.3 "consolidate, don't duplicate"): the three
# scattered files named in the plan keep their non-law coverage —
#   t/model_character_invariants.t — model-layer validation units
#     (skill ranges, validate_save against direct hash tampering);
#   t/ap_ownership.t — the P2.1 AP-ownership regression gate (transitions
#     table as single cost source; read sides follow write sides);
#   t/pawn_ap_exhaustion.t — the pawn broker exhaustion flow.
# The §7 law assertions themselves live here, through production entry
# points (HTTP routes, maintenance callback, finalizer), not re-simulated
# setCol arithmetic.
#
# Doc-drift TODOs found while writing this file (filed in
# docs/plan_test_bed_confidence.md as F3/F4, pending user decision):
#   - §7.12 says bot events go to a separate transcript_bots.jsonl; the
#     code (and GAME_MECHANICS.md) route ALL events through the one main
#     transcript. The law-12 subtest pins the real behavior.
#   - §7.7 says decayed_value is "never rendered", but the /shed JSON
#     API carries it (documented in TUNING.md: bots read it) and the
#     fragment renders it through artifact_value_label tiers. The law-7
#     subtest pins the actual contract: player UI sees ranges/labels.

# ── Fixture ──────────────────────────────────────────────────────────
# One app + account + character (+ optional shed items) per tempdir,
# following the ap_ownership.t/_setup pattern. Subtests that share $w
# share one app boot; destructive subtests (rollover, finalization) get
# their own world.

sub _world {
    my %opts = @_;
    my $name   = $opts{username} // 'player';
    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;

    MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
        ->create(
            id => 's1', label => 'Test', status => 'active',
            day => $opts{day} // 1, length => $opts{length} // 30,
            faction_state => {
                syndicate => {
                    # Nonzero so the day-1 climate has a dominant
                    # faction (a zero-influence world trips an
                    # uninitialized-leader warning in Crier).
                    influence => 5, artifacts_received => 0,
                    intake_by_trait => {}, daily_intake => 0,
                    days_since_purchase => 0, name => 'The Syndicate',
                },
            },
        )->save;

    my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
    my $a = $accts->create(username => $name);
    $a->save;

    my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
    $chars->create(
        name => $name, account_id => $a->getCol('id'), season_id => 's1',
        score => $opts{score} // 0, scrap => $opts{scrap} // 0,
        action_points => $opts{ap} // 15, action_points_max => $opts{ap_max} // 15,
        is_bot => $opts{is_bot} // 0,
    )->save;

    if ($opts{shed_items}) {
        my ($char) = @{ $chars->find(sub { $_[0]->{account_id} eq $a->getCol('id') }) };
        my $shed = MagicMountain::Model::ShedItem->new(file => "$dataDir/shed.json");
        for my $i (1 .. $opts{shed_items}) {
            $shed->create(
                char_id => $char->getCol('id'), artifact_id => "thermal_box_001",
                original_value => 20, decayed_value => 20,
                condition => 'fresh', days_in_shed => 0,
                instability => 0, stage => 'stable', push_count => 0,
                has_evolved => 0, behaviors => ['thermal'],
                estimated_value_min => 16, estimated_value_max => 24,
            )->save;
        }
    }

    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');
    $t->post_ok('/sessions', json => { displayName => $name })->status_is(200);
    return ($t, { dataDir => $dataDir, account => $a });
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

# A second browser against the SAME app (fresh cookie jar), with the
# same Accept hook TestEnv installs — without it, respond_to() cannot
# negotiate the JSON clauses and the route answers 204.
sub _mojo_on {
    my ($app) = @_;
    my $t2 = Test::Mojo->new($app);
    $t2->app->log->level('fatal');
    $t2->ua->on(start => sub {
        my ($ua, $tx) = @_;
        my $ct = $tx->req->headers->content_type // '';
        $tx->req->headers->accept('application/json') if $ct eq 'application/json';
    });
    return $t2;
}

# The CSRF token rides along on every 200 activity response, but error
# responses (409 etc.) omit it — so a stale _csrf() read can hand back
# ''. Refresh it from the session by re-posting the (idempotent) login.
sub _refresh_csrf {
    my ($t, $name) = @_;
    $t->post_ok('/sessions', json => { displayName => $name })->status_is(200);
    return _csrf($t);
}

sub _char {
    my ($t, $name) = @_;
    $t->app->characters->load;
    my ($char) = grep { $_->getCol('name') eq $name }
        @{ $t->app->characters->find(sub { 1 }) };
    return $char;
}

# Force a deterministic prospecting outcome by writing artifact state
# through the activity's public column accessor (the pattern
# t/activity_prospecting.t uses). Returns the activity id.
sub _seed_artifact {
    my ($t, $name, %art) = @_;
    my $char = _char($t, $name);
    my $act_id = $char->getCol('pending_activity_id');
    ok($act_id, 'activity in flight');
    my $act = $t->app->prospecting->get($act_id) or return;
    my $a = $act->artifact or die "no artifact on activity $act_id";
    $a->{$_} = $art{$_} for keys %art;
    $act->artifact($a);
    $act->save;
    return $act_id;
}

# Top the character's AP back up between subtests. AP is spent by the
# laws under test (that's the point); each subtest that needs a fresh
# expedition states its own precondition instead of leaking one.
sub _give_ap {
    my ($t, $name, $ap) = @_;
    my $char = _char($t, $name);
    $char->setCol('action_points', $ap);
    $char->save;
}

# ── Shared world for the non-destructive law subtests ───────────────
my ($t, $w) = _world(username => 'invariant', shed_items => 1);

# ═══════════════════════════════════════════════════════════════════════
# §7.1 — Prospecting and selling are separate activities; AP deducted at
# begin, non-refundable. Costs are configurable, never hardcoded.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.1 AP is deducted at begin and never refunded (collapse)' => sub {
    my $csrf = _csrf($t);

    # Begin deducts exactly the transitions-table cost (2 AP).
    my $char = _char($t, 'invariant');
    my $ap_before = $char->getCol('action_points');
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    $char = _char($t, 'invariant');
    is($char->getCol('action_points'), $ap_before - 2,
        'begin deducts the 2-AP cost');

    # Force a collapse: instability at max makes the zero-anchored
    # collapse formula hit 1.0, so the push always collapses.
    _seed_artifact($t, 'invariant',
        instability => 14, max_instability => 14,
        state_thresholds => { stable => 0.30, strained => 0.65 });
    my $ap_mid = _char($t, 'invariant')->getCol('action_points');
    $t->post_ok('/prospecting/push' => {'X-CSRF-Token' => $csrf})->status_is(200);
    is($t->tx->res->json->{result}, 'collapse', 'forced push collapses');

    # §7.1 + §7.5: collapse refunds nothing — AP stays spent, no scrap,
    # no score, and no shed item appears (zero salvage). The fixture's
    # shed item is still there; the count must be unchanged.
    my $after = _char($t, 'invariant');
    is($after->getCol('action_points'), $ap_mid,
        'collapse does not refund the begin AP');
    is($after->getCol('scrap'), 0, 'collapse awards no scrap');
    is($after->getCol('score'), 0, 'collapse awards no score');
    $t->app->shed->load;
    is(scalar @{ $t->app->shed->find(sub { 1 }) }, 1,
        'collapse adds no shed item (zero salvage)');
};

subtest '§7.1 AP costs come from config/transitions, never hardcoded' => sub {
    # The cost owner is the transitions table + season daily modifiers
    # (Prospecting::begin_ap_cost). Raising the season modifier must
    # raise the real begin cost — a hardcoded 2 would sail past.
    # (Read-side derivation is ap_ownership.t's job; this proves the
    # write side follows config.)
    my $season = $t->app->active_season;
    $season->setCol('daily_modifiers', { prospect_ap_cost => 4 });
    $season->save;

    my $char = _char($t, 'invariant');
    $char->setCol('action_points', 3);   # enough for the base cost, not 4
    $char->save;

    my $csrf = _csrf($t);
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})
      ->status_is(409)
      ->json_like('/error', qr/AP exhausted/);

    $season->setCol('daily_modifiers', {});
    $season->save;
};

# ═══════════════════════════════════════════════════════════════════════
# §7.4 — Score is cumulative sale value, never decreases. Scrap is
# spendable and may decrease; score is never reduced by scrap spending.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.4 a sale raises scrap AND score by the same amount' => sub {
    # The previous subtest ended on a 409 (no csrf_token in the body),
    # so refresh the token from the session before the first write.
    my $csrf = _refresh_csrf($t, 'invariant');
    $t->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);

    # Force a guaranteed match sale: the customer desires exactly the
    # shed item's trait, has budget, and never settles on mismatches.
    my $char = _char($t, 'invariant');
    my $act = $t->app->market->get($char->getCol('pending_activity_id'));
    my $cust = $act->customer;
    $cust->{desired_behaviors} = ['thermal'];
    $cust->{settle_chance} = 0;
    $cust->{soft_budget} = 10_000;
    $cust->{absolute_budget} = 10_000;
    $act->customer($cust);
    $act->save;

    my ($item) = @{ $t->app->shed->find(sub { $_[0]->{char_id} eq $char->getCol('id') }) };
    my $item_id = $item->getCol('id');
    my $decayed = $item->getCol('decayed_value');

    my $scrap_before = $char->getCol('scrap');
    my $score_before = $char->getCol('score');

    $t->post_ok('/market/offer' => {'X-CSRF-Token' => $csrf}, json => { shed_item_id => $item_id })
      ->status_is(200);
    my $view = $t->tx->res->json;
    is($view->{result}, 'sold', 'forced offer sells');

    my $after = _char($t, 'invariant');
    my $awarded = $view->{value};
    ok($awarded > 0, 'sale awarded value');
    is($after->getCol('scrap'), $scrap_before + $awarded, 'scrap rose by the awarded value');
    is($after->getCol('score'), $score_before + $awarded, 'score rose by the same amount');
    cmp_ok($decayed, '>', 0, 'sanity: item had value');
};

subtest '§7.4 spending scrap never reduces score' => sub {
    # Skill purchase is the canonical scrap spend (SkillTraining.pm:
    # scrap down by the level cost, score untouched). Seed a known
    # balance so the assertion is independent of the sale above.
    my $char = _char($t, 'invariant');
    $char->setCol('scrap', 500);
    $char->save;
    my $scrap_before = 500;
    my $score_before = _char($t, 'invariant')->getCol('score');

    my $csrf = _csrf($t);
    $t->post_ok('/skills/purchase' => {'X-CSRF-Token' => $csrf}, json => { skill_id => 'prospecting' })
      ->status_is(200)
      ->json_is('/ok' => 1);

    my $after = _char($t, 'invariant');
    is($after->getCol('scrap'), $scrap_before - 100, 'scrap decreased by the cost');
    is($after->getCol('score'), $score_before, 'score untouched by scrap spending');
};

subtest '§7.4 the model rejects any score decrease' => sub {
    my $char = _char($t, 'invariant');
    my $score = $char->getCol('score');
    eval { $char->setCol('score', $score - 1) };
    like($@, qr/invariant: score must never decrease/,
        'setCol refuses to lower score');
    eval { $char->setCol('score', -5) };
    like($@, qr/invariant: score/, 'setCol refuses a negative score');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.6 — At most one evolution (breakthrough) per artifact.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.6 an artifact evolves at most once' => sub {
    my $csrf = _csrf($t);
    _give_ap($t, 'invariant', 15);

    # Guaranteed breakthrough: can_evolve, chance 1.0, no collapse risk.
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    _seed_artifact($t, 'invariant',
        can_evolve => 1, has_evolved => 0, evolution_chance => 1.0,
        evolution_threshold => 0, instability => 0,
        instability_growth_min => 0, instability_growth_max => 0,
        max_instability => 100_000, value => 50,
        breakthrough_multiplier_min => 2.0, breakthrough_multiplier_max => 2.0);

    $t->post_ok('/prospecting/push' => {'X-CSRF-Token' => $csrf})->status_is(200);
    is($t->tx->res->json->{result}, 'breakthrough', 'first push breaks through');

    # The evolved artifact sits in the shed with has_evolved=1 — it can
    # never re-evolve: evolution only fires during prospecting pushes,
    # and the shed copy is flagged.
    $t->app->shed->load;
    my @evolved = @{ $t->app->shed->find(sub { $_[0]->{has_evolved} }) };
    is(scalar @evolved, 1, 'exactly one evolved shed item');
    is($evolved[0]->getCol('has_evolved'), 1, 'shed item flagged has_evolved');

    # Defense in depth: even a live artifact carrying has_evolved=1 with
    # a 1.0 chance must not fire a second breakthrough.
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    _seed_artifact($t, 'invariant',
        can_evolve => 1, has_evolved => 1, evolution_chance => 1.0,
        evolution_threshold => 0, instability => 0,
        instability_growth_min => 0, instability_growth_max => 0,
        max_instability => 100_000, value => 50);
    $t->post_ok('/prospecting/push' => {'X-CSRF-Token' => $csrf})->status_is(200);
    isnt($t->tx->res->json->{result}, 'breakthrough',
        'has_evolved=1 blocks a second breakthrough even at chance 1.0');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.10 — Faction standing/influence must never alter push/collapse
# physics. Proven behaviorally: identical seeded push sequences with and
# without a maximal standing/influence profile.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.10 standing and influence do not alter push physics' => sub {
    my $csrf = _csrf($t);

    # One seeded run: begin, then push until the activity ends or 8 pushes
    # land. Each push re-zeros instability/push state so the sequence
    # depends only on the RNG stream, and records the observable outcome.
    my $run = sub {
        srand(7);
        _give_ap($t, 'invariant', 15);
        $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
        my $char = _char($t, 'invariant');
        my $act_id = $char->getCol('pending_activity_id');
        ok($act_id, 'expedition in flight');
        my @seq;
        for (1 .. 8) {
            my $act = $t->app->prospecting->get($act_id) or last;
            my $art = $act->artifact or last;
            $art->{instability} = 0;
            $art->{push_count} = 0;
            $art->{has_evolved} = 0;
            $art->{can_evolve} = 0;    # isolate push physics from evolution RNG
            my $writer = $t->app->prospecting->get($act_id);
            $writer->artifact($art);
            $writer->save;
            $t->post_ok('/prospecting/push' => {'X-CSRF-Token' => $csrf})->status_is(200);
            my $view = $t->tx->res->json // {};
            my $act2 = $t->app->prospecting->get($act_id);
            my $art2 = $act2 ? $act2->artifact : undef;
            push @seq, join('|',
                $view->{result} // '?',
                $art2 ? ($art2->{instability} // '-') : '-',
                $art2 ? ($art2->{value} // '-') : '-',
                $art2 ? ($art2->{stage} // '-') : '-',
            );
            last unless $act2 && $act2->artifact;
        }
        # Clean up: end any live expedition so the next run begins fresh.
        if (_char($t, 'invariant')->getCol('pending_activity_id')) {
            $t->post_ok('/prospecting/stop' => {'X-CSRF-Token' => $csrf})->status_is(200);
        }
        return join(',', @seq);
    };

    my $baseline = $run->();
    ok(length $baseline, 'baseline run produced a sequence');

    # Now load a maximal rival profile: top standing everywhere, a heavy
    # faction lead, dominant-faction climate. Push physics must not read
    # any of it (no new multiplier terms — §7.11 keeps pressure out of
    # push/collapse too).
    my $char = _char($t, 'invariant');
    $char->setCol('standing', { syndicate => 10, libremount => 10, faculty => 10 });
    $char->setCol('faction_sales', { syndicate => 9, libremount => 5 });
    $char->save;
    my $season = $t->app->active_season;
    $season->setCol('faction_state', {
        syndicate => { influence => 999, artifacts_received => 9,
                       intake_by_trait => {}, daily_intake => 0,
                       days_since_purchase => 0, name => 'The Syndicate' },
    });
    $season->save;

    is($run->(), $baseline,
        'seeded push sequence identical under max standing/influence');

    # Reset the profile so later subtests see a neutral world.
    $char = _char($t, 'invariant');
    $char->setCol('standing', {});
    $char->setCol('faction_sales', {});
    $char->save;
    $season->setCol('faction_state', {
        syndicate => { influence => 0, artifacts_received => 0,
                       intake_by_trait => {}, daily_intake => 0,
                       days_since_purchase => 0, name => 'The Syndicate' },
    });
    $season->save;
};

# ═══════════════════════════════════════════════════════════════════════
# §7.11 — PvP pressures ride the existing market vocabulary (saturation,
# irritation, budget) as ONE-WAY DOWNWARD clamps; purge lazily on read.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.11 the saturation floor only pulls multipliers down' => sub {
    my $app = $t->app;
    my $rules = MagicMountain::Service::Market->new(
        app      => $app,
        factions => $app->market->content_data->{factions} // [],
    );
    my $season = $app->active_season;

    # Saturation from intake: discount grows with intake, capped at the
    # configured max (0.50).
    $season->setCol('faction_state', {
        syndicate => { intake_by_trait => { thermal => 4 }, influence => 0 },
    });
    $season->save;
    my $behaviors = ['thermal'];

    my $no_floor = $rules->dynamic_multiplier($season, 'syndicate', $behaviors);
    my $at_floor = $rules->dynamic_multiplier($season, 'syndicate', $behaviors, 0.90);
    cmp_ok($at_floor, '<=', $no_floor,
        'a floor below the natural factor pulls the multiplier down');

    # One-way: a floor ABOVE the natural factor must not raise it.
    my $raised = $rules->dynamic_multiplier($season, 'syndicate', $behaviors, 0.99);
    cmp_ok($raised, '<=', $no_floor,
        'a floor above the natural factor never raises the multiplier');
    is($raised, $no_floor, 'upward pressure is a no-op (clamp is downward-only)');

    $season->setCol('faction_state', {
        syndicate => { intake_by_trait => {}, influence => 0 },
    });
    $season->save;
};

subtest '§7.11 pressure budget/irritation clamps are downward-only' => sub {
    my $app = $t->app;
    my $rules = MagicMountain::Service::Market->new(
        app      => $app,
        factions => $app->market->content_data->{factions} // [],
    );
    my ($faction) = @{ $rules->factions };
    my $char = _char($t, 'invariant');

    srand(11);
    my $plain = $rules->build_customer(faction => $faction, char => $char, base_budget => 50);

    # outbid pressure: budget_ratio 0.8 cuts the absolute budget...
    my $pressed = $rules->build_customer(
        faction => $faction, char => $char, base_budget => 50,
        budget_ratio => 0.8,
    );
    cmp_ok($pressed->{absolute_budget}, '<=', $plain->{absolute_budget},
        'budget ratio 0.8 only lowers the budget');
    is($pressed->{absolute_budget}, int($plain->{absolute_budget} * 0.8),
        'the cut is exactly the configured ratio');

    # ...and a ratio of 1.0 (no pressure) changes nothing.
    my $neutral = $rules->build_customer(
        faction => $faction, char => $char, base_budget => 50,
        budget_ratio => 1.0,
    );
    is($neutral->{absolute_budget}, $plain->{absolute_budget},
        'ratio 1.0 is a no-op');

    # irritation floor: sets irritation (the downward direction for a
    # customer's patience is an UPWARD irritation number, but the clamp
    # itself only ever replaces the rolled value when a pressure fires;
    # with no pressure the roll stands).
    my $floored = $rules->build_customer(
        faction => $faction, char => $char, base_budget => 50,
        irritation_floor => 3,
    );
    is($floored->{irritation}, 3, 'irritation floor applies when pressure fires');
    cmp_ok($plain->{irritation}, '>=', 0, 'unpressured irritation is non-negative');
};

subtest '§7.11 pressures purge lazily on read — no maintenance hook' => sub {
    my $app = $t->app;

    # Create a pressure row directly, then let a read-side query purge
    # it: fully-consumed rows go away regardless of age, stale rows go
    # away past max age. No maintenance call involved.
    $app->pressures->create(
        attacker_id => 'a1', target_id => 't1', faction_id => 'syndicate',
        effect_type => 'corner_market',
        target_consumed => 1, attacker_consumed => 1,
    )->save;
    is(scalar @{ $app->pressures->find(sub { 1 }) }, 1, 'pressure row created');

    $app->pressures->load;
    $app->pressures->find_active_for_target('t1', 'syndicate', 7);
    is(scalar @{ $app->pressures->find(sub { 1 }) }, 0,
        'fully-consumed row purged by the read, not by maintenance');

    # Stale (older than max age) unconsumed rows purge the same way.
    $app->pressures->create(
        attacker_id => 'a1', target_id => 't2', faction_id => 'syndicate',
        effect_type => 'outbid',
    )->save;
    my ($stale) = @{ $app->pressures->find(sub { $_[0]->{target_id} eq 't2' }) };
    $stale->setCol('createdAt', CORE::time - (30 * 86400));
    $stale->save;

    $app->pressures->load;
    $app->pressures->find_active_for_target('t2', 'syndicate', 7);
    is(scalar @{ $app->pressures->find(sub { $_[0]->{target_id} eq 't2' }) }, 0,
        'stale unconsumed row purged on read');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.2 — Only the maintenance callback advances the season clock,
# refreshes AP, or applies decay. §7.3 — Active activity rows survive
# day rollover.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.2 the maintenance callback advances day, refreshes AP, decays' => sub {
    my ($rt, $rw) = _world(username => 'rollover', ap => 5, shed_items => 1);
    my $app = $rt->app;

    my $season = $app->seasons->get('s1');
    is($season->getCol('day'), 1, 'season starts on day 1');
    my $char = _char($rt, 'rollover');
    is($char->getCol('action_points'), 5, 'character starts with partial AP');

    my $maint = $app->maintenance;
    $maint->on_maintenance->($maint);    # the production rollover entry point

    $season = $app->seasons->get('s1');
    is($season->getCol('day'), 2, 'maintenance advanced the season clock');

    $app->characters->load;
    my $refreshed = $app->characters->get($char->getCol('id'));
    is($refreshed->getCol('action_points'), $refreshed->getCol('action_points_max'),
        'maintenance refreshed AP to max');

    $app->shed->load;
    my ($item) = @{ $app->shed->find(sub { 1 }) };
    is($item->getCol('days_in_shed'), 1, 'maintenance applied one decay tick');
};

subtest '§7.3 an active activity survives day rollover' => sub {
    # Same world as the §7.2 subtest would be, but rollover must not
    # touch the in-flight expedition: row, phase, artifact state, and the
    # pending FK all survive (discarded only at season finalization).
    my ($rt, $rw) = _world(username => 'survivor', ap => 15);
    my $app = $rt->app;
    my $csrf = _csrf($rt);

    $rt->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    my $char = _char($rt, 'survivor');
    my $act_id = $char->getCol('pending_activity_id');
    ok($act_id, 'expedition in flight');
    my $act = $app->prospecting->get($act_id);
    my $art_before = $act->artifact;
    my $value_before = $art_before->{value};

    my $maint = $app->maintenance;
    $maint->on_maintenance->($maint);

    $app->activities->load;
    my $survived = $app->prospecting->get($act_id);
    ok($survived, 'activity row survived rollover');
    is($survived->phase, 'processing', 'phase unchanged');
    is($survived->artifact->{value}, $value_before, 'artifact state unchanged');

    $app->characters->load;
    my $after = $app->characters->get($char->getCol('id'));
    is($after->getCol('pending_activity_id'), $act_id,
        'pending_activity_id still points at the expedition');
};

subtest '§7.2 no controller rolls the day over' => sub {
    # Structural half of §7.2: the season clock, AP refresh, and decay
    # belong to the maintenance callback alone. Scan every controller
    # for rollover calls.
    my @controllers = grep { -f } glob("$FindBin::Bin/../lib/MagicMountain/Controller/*.pm");
    ok(scalar @controllers > 0, 'controller files found');
    for my $file (sort @controllers) {
        open my $fh, '<', $file or die "Cannot open $file: $!";
        my $content = do { local $/; <$fh> };
        close $fh;
        (my $label = $file) =~ s|.*/lib/||;
        ok($content !~ /\b(run_day|on_maintenance|daily_maintenance|catch_up_missed_cycles)\b/,
            "$label never calls a maintenance rollover");
        ok($content !~ /setCol\(\s*'day'/,
            "$label never writes the season day");
    }
};

# ═══════════════════════════════════════════════════════════════════════
# §7.7 — Estimated values are ranges; the exact decayed_value is
# server-only, never rendered. §7.8 — Decay never destroys artifacts;
# fading items remain sellable.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.7 player views carry ranges; the exact value is API-only' => sub {
    # JSON API: the shed item view exposes the estimate range for player
    # consumption. The exact decayed_value is present because bots read
    # it off /shed (TUNING.md) — it is data for the bot economy, not a
    # rendered figure.
    $t->get_ok('/shed')->status_is(200);
    my $items = $t->tx->res->json->{shed};
    ok($items && @$items, 'shed JSON lists items');
    my $item = $items->[0];
    ok(defined $item->{estimated_value_min}, 'estimate min exposed');
    ok(defined $item->{estimated_value_max}, 'estimate max exposed');
    cmp_ok($item->{estimated_value_min}, '<=', $item->{decayed_value},
        'range brackets the exact value (min)');
    cmp_ok($item->{estimated_value_max}, '>=', $item->{decayed_value},
        'range brackets the exact value (max)');

    # Fragment (HTML) view: the ledger renders the value through
    # artifact_value_label tiers — a label, never the raw number.
    $t->get_ok('/shed?_format=fragment')->status_is(200);
    my $body = $t->tx->res->body;
    like($body, qr/mm-ledger-card/, 'fragment renders the ledger');
    unlike($body, qr/Valuation:\s*\Q$item->{decayed_value}\E/,
        'fragment does not render the raw decayed value');
};

subtest '§7.8 decay floors at the fading multiplier; fading items stay sellable' => sub {
    # Unit: even after decades in the shed, decayed_value never drops
    # below the fading floor (40% of original) and the item is never
    # destroyed — compute_decay floors the multiplier.
    my $dir = tempdir(CLEANUP => 1);
    my $shed = MagicMountain::Model::ShedItem->new(file => "$dir/shed.json");
    my $item = $shed->create(
        char_id => 'c1', artifact_id => 'thermal_box_001',
        original_value => 100, decayed_value => 100,
        condition => 'fresh', days_in_shed => 0,
        behaviors => ['thermal'],
    );
    $item->save;

    my ($cond, $mult);
    for my $day (1 .. 60) {
        ($mult) = $item->apply_daily_decay;
    }
    is($item->getCol('condition'), 'fading', 'item reached fading condition');
    cmp_ok($mult, '>=', 0.40, 'multiplier floored at the fading rate');
    cmp_ok($item->getCol('decayed_value'), '>=', 40,
        'decayed value floored at 40% of original — never destroyed');
    ok($item->getCol('id'), 'shed row still exists after 60 decay ticks');

    # Behaviorally: a fading item is still sellable — the market offer
    # path has no condition gate, so a forced offer on a faded item sells.
    my ($rt2) = _world(username => 'fading-seller', shed_items => 0);
    my $app2 = $rt2->app;
    my $char2 = _char($rt2, 'fading-seller');
    my $faded = $app2->shed->create(
        char_id => $char2->getCol('id'), artifact_id => 'thermal_box_001',
        original_value => 100, decayed_value => 40,
        condition => 'fading', days_in_shed => 30,
        instability => 0, stage => 'stable', push_count => 0,
        has_evolved => 0, behaviors => ['thermal'],
        estimated_value_min => 32, estimated_value_max => 48,
    );
    $faded->save;

    my $csrf2 = _csrf($rt2);
    $rt2->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf2})->status_is(200);
    $char2 = _char($rt2, 'fading-seller');    # re-fetch: begin set the pending FK
    my $act2 = $app2->market->get($char2->getCol('pending_activity_id'));
    my $cust2 = $act2->customer;
    $cust2->{desired_behaviors} = ['thermal'];
    $cust2->{settle_chance} = 0;
    $cust2->{soft_budget} = 10_000;
    $cust2->{absolute_budget} = 10_000;
    $act2->customer($cust2);
    $act2->save;

    $rt2->post_ok('/market/offer' => {'X-CSRF-Token' => $csrf2},
        json => { shed_item_id => $faded->getCol('id') })
      ->status_is(200);
    is($rt2->tx->res->json->{result}, 'sold',
        'a fading item still sells — decay never destroyed it');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.9 — Season-end: unsold shed items liquidate at 25% of decayed value
# (clearance) before characters are deleted; SeasonRecords are written
# and verified first.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.9 finalization: clearance, verified records, then deletion' => sub {
    my ($ft, $fw) = _world(username => 'finalist', score => 10, scrap => 5);
    my $app = $ft->app;

    # One unsold shed item worth 40 decayed → clearance = int(40 * 0.25) = 10.
    my $char = _char($ft, 'finalist');
    my $shed = $app->shed;
    my $item = $shed->create(
        char_id => $char->getCol('id'), artifact_id => 'thermal_box_001',
        original_value => 100, decayed_value => 40,
        condition => 'settling', days_in_shed => 3,
        behaviors => ['thermal'],
    );
    $item->save;

    MagicMountain::Service::SeasonFinalizer->new(app => $app)->finalize;

    # Clearance: scrap and score each gained the 25% liquidation value.
    $app->characters->load;
    is(scalar @{ $app->characters->find(sub { $_[0]->{season_id} eq 's1' }) }, 0,
        'characters deleted after finalization');

    $app->season_records->load;
    my ($rec) = @{ $app->season_records->find(sub { $_[0]->{season_id} eq 's1' }) };
    ok($rec, 'SeasonRecord written');
    is($rec->getCol('final_scrap'), 5 + 10, 'record captured post-clearance scrap');
    is($rec->getCol('final_score'), 10 + 10, 'record captured post-clearance score');

    # The clearance award itself is only observable through the record
    # (characters are gone): re-derive from the disposition-free path —
    # the record is the verified artifact of the order "records first,
    # deletion after" (§7.9). The finalizer dies if the record count
    # ever mismatches the participant count.
    is($rec->getCol('rank'), 1, 'single participant is rank 1');

    # Shed liquidated: no rows survive for the season.
    $app->shed->load;
    is(scalar @{ $app->shed->find(sub { 1 }) }, 0, 'unsold items liquidated');

    my $season = $app->seasons->get('s1');
    is($season->getCol('status'), 'archived', 'season archived');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.12 — Transcript is fire-and-forget JSONL via the inherited
# _log_event wrapper; activities never own the file handle (the
# structural half is enforced by t/architecture.t).
#
# TODO(F3): §7.12's last clause ("Bot events go to a separate
# transcript_bots.jsonl") contradicts the code and GAME_MECHANICS.md,
# which require ALL events — bots included — in the one main transcript
# for per-player metrics. This subtest pins the real behavior; the doc
# rewrite is pending user decision.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.12 one main JSONL transcript; every event flows through it' => sub {
    my $app = $t->app;

    # A player action lands in the transcript as JSONL with a ts.
    # (The previous subtest ended on an HTML fragment response, which
    # carries no JSON body — refresh the csrf token first.)
    my $events_before = scalar @{ $app->transcript->all_events };
    my $csrf = _refresh_csrf($t, 'invariant');
    _give_ap($t, 'invariant', 15);
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    my $events = $app->transcript->all_events;
    cmp_ok(scalar @$events, '>', $events_before, 'action appended transcript events');
    my ($start) = grep { ($_->{type} // '') eq 'artifact_start' } @$events;
    ok($start, 'artifact_start event present');
    ok(defined $start->{ts}, 'event carries an auto-populated timestamp');

    # Bot events ride the SAME transcript, tagged is_bot (F3: §7.12's
    # separate-file clause is doc drift; GAME_MECHANICS.md is current).
    my $accts = $app->accounts;
    my $bot_acct = $accts->create(username => 'botwitness');
    $bot_acct->save;
    my $chars = $app->characters;
    $chars->load;
    my $bot_char = $chars->create(
        name => 'botwitness', account_id => $bot_acct->getCol('id'), season_id => 's1',
        score => 0, scrap => 0, action_points => 15, action_points_max => 15,
        is_bot => 1, bot_profile_id => 'prospector',
    );
    $bot_char->save;

    # Bots log in with the service token: a bot character without it is
    # refused (403 'Bot account' in _build_session), the token path is
    # how the real bot-turn authenticates.
    my $bt = _mojo_on($app);
    my $svc_token = $app->config->{bot_service_token} // '';
    ok(length $svc_token, 'bot service token configured');
    $bt->post_ok('/sessions' => {'X-Bot-Service-Token' => $svc_token}
          => json => { displayName => 'botwitness' })->status_is(200);
    my $bot_csrf = $bt->tx->res->json->{csrf_token} // '';
    $bt->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $bot_csrf})->status_is(200);

    $events = $app->transcript->all_events;
    my ($bot_start) = grep {
        ($_->{type} // '') eq 'artifact_start' && ($_->{is_bot} // 0)
    } @$events;
    ok($bot_start, 'bot action logged to the main transcript with is_bot=1');

    # Exactly one transcript file per data dir — no transcript_bots.jsonl.
    my @transcript_files = grep { /transcript.*\.jsonl$/ } glob("$w->{dataDir}/*.jsonl");
    is(scalar @transcript_files, 1,
        'exactly one transcript file exists (main transcript only)');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.13 — Factions are data (content/factions.yml), not class hierarchies.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.13 factions are YAML data with no class hierarchy' => sub {
    # The market activity loads factions from the content file; every
    # faction is a plain hashref with the data contract's keys.
    my $factions = $t->app->market->content_data->{factions};
    ok($factions && @$factions, 'factions loaded from content data');
    for my $f (@$factions) {
        is(ref $f, 'HASH', "$f->{id} is a plain hash, not an object");
        ok(defined $f->{id} && defined $f->{name}, "$f->{id} carries id/name data");
        ok(ref $f->{interests} eq 'ARRAY', "$f->{id} interests are data");
    }

    # No MagicMountain::Faction* class hierarchy exists under lib/.
    my @faction_classes;
    find({
        wanted => sub {
            return unless -f $_ && /\.pm$/;
            push @faction_classes, $_ if m{lib/MagicMountain/Faction};
        },
        no_chdir => 1,
    }, "$FindBin::Bin/../lib");
    is(scalar @faction_classes, 0,
        'no MagicMountain::Faction* modules — factions stay data');
};

# ═══════════════════════════════════════════════════════════════════════
# §7.14 — Display names unique; sessions enforced server-side;
# progressive onboarding bitmasks affect UI visibility only, never
# server gating.
# ═══════════════════════════════════════════════════════════════════════

subtest '§7.14 display names are unique' => sub {
    # Logging in twice with the same display name resolves to ONE
    # account: the second login is the same playerId, and the accounts
    # table holds exactly one row for the name.
    my $t2 = _mojo_on($t->app);
    $t2->post_ok('/sessions', json => { displayName => 'dupe-player' })->status_is(200);
    my $first_id = $t2->tx->res->json->{player}{id};
    ok($first_id, 'first login created an account');

    $t2->post_ok('/sessions', json => { displayName => 'dupe-player' })->status_is(200);
    my $second_id = $t2->tx->res->json->{player}{id};
    is($second_id, $first_id, 'second login resolves to the same account');

    $t2->app->accounts->load;
    my @rows = @{ $t2->app->accounts->find(sub { $_[0]->{username} eq 'dupe-player' }) };
    is(scalar @rows, 1, 'exactly one account row for the display name');
};

subtest '§7.14 sessions are enforced server-side' => sub {
    # Without a session cookie, a write route is refused — JSON clients
    # get 401, never a silent pass.
    my $t2 = _mojo_on($t->app);
    $t2->post_ok('/market/begin', json => {})
      ->status_is(401)
      ->json_is('/error' => 'Not logged in');
};

subtest '§7.14 onboarding bitmask never gates server responses' => sub {
    # The 'invariant' character has onboarding=0 (fresh bitmask): every
    # core route still serves 200. Onboarding is UI-visibility state
    # (notices), never a server-side gate.
    my $char = _char($t, 'invariant');
    is($char->getCol('onboarding') // 0, 0, 'character starts with an empty bitmask');

    # Clear any in-flight expedition first: /idle answers 204 while one
    # is running (a legitimate "busy" state, not a gate).
    if ($char->getCol('pending_activity_id')) {
        my $csrf = _refresh_csrf($t, 'invariant');
        $t->post_ok('/prospecting/stop' => {'X-CSRF-Token' => $csrf})->status_is(200);
    }

    for my $route (qw(/nav /idle /shed /home /skills /account /player)) {
        $t->get_ok($route)->status_is(200, "$route serves an un-onboarded character");
    }
};

done_testing;