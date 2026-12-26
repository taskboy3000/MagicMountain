use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use Test::Mojo;
use File::Temp qw(tempdir);
use File::Slurp qw(write_file read_file);
use Mojo::JSON qw(decode_json);
use YAML::XS qw(Dump);

use_ok('MagicMountain::Command::simulate');
use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;
use MagicMountain::Model::ShedItem;

# File-scope convention (same as t/bot_simulate.t): skip the boot-time
# season check — this file seeds its own worlds. The simulate command
# localizes its own copy for its run.
$ENV{MM_SKIP_SEASON_CHECK} = 1;

# ── Sim-vs-prod parity (plan_test_bed_confidence.md item 2.4) ─────────
#
# Permanently catches the "sims measured a different economy than
# production" bug class. P2.1 fixed exactly that: sims seeded bot
# characters with a literal AP 15 while production ran the config's 20,
# so every sim balance readout was measured on a different economy —
# and nothing failed when it happened. The divergence could reappear
# silently; this file is the gate.
#
# Both worlds drive the SAME production machinery: the simulate command
# runs Bot::Agent over an in-process UA against the real routes (exactly
# what Command::bot_turn does against the daemon), and the HTTP side
# drives the same routes through Test::Mojo. What is pinned here:
#
#   1. Sim AP economy  — sim bots are seeded with the config's
#      default_action_points (the P2.1 regression gate), and no sim
#      event ever reports more AP than that cap.
#   2. Event resolution — a seeded choice event resolves through the
#      HTTP path (the resolve_event call the sim routine makes), and
#      the resolution lands in the transcript as event_choice.
#   3. Shared vocabulary — the event types the HTTP path emits for a
#      prospecting flow are all produced by the sim too (sim ⊇ HTTP):
#      the sim measures the same economy the HTTP path runs.
#   4. One economy across the daily cycle — the production maintenance
#      callback (the same one simulate invokes between bot days) resets
#      AP to the character's cap; a human character seeded with an AP
#      deliberately DIFFERENT from the config default proves the reset
#      follows the character, not a hardcoded number.
#
# Event AP accounting: Activity::_log_event stamps every activity event
# with the character's action_points AFTER the action's cost and the
# action's transitions-table ap_cost (AP ownership, Activity.pm). Begin
# deducts the season-effective cost; day 1 has no daily modifiers, so
# event AP == cap - transitions cost exactly.
#
# Events are suppressed in test mode (MM_EVENTS unset) and no content
# file defines a choice event yet, so choice resolution is seeded
# through the activity model — the established forcing pattern
# (t/contract_actions.t, t/activity_prospecting.t).

my @TEST_PROFILES = (
    {
        id           => 'parity_push',
        display_name => 'Parity Pusher',
        push_policy  => { name => 'fixed_pushes', params => { max => 3 } },
        sell_policy  => { name => 'opportunist', params => {} },
        skill_policy => { name => 'never' },
    },
);

# The HTTP-side character runs an AP cap deliberately different from the
# config default (20) so the assertions below can tell "follows the
# character/config" from "hardcoded".
use constant PARITY_AP => 21;

sub _jsonl_events {
    my ($file) = @_;
    return [ map { decode_json($_) } grep { length } read_file($file) ];
}

# ── Sim side ───────────────────────────────────────────────────────────
# One app per simulation (the simulate command rewrites model files and
# swaps MM_DATA_DIR), self-contained profile — never the live bots.yml.
#
# The sim finalizes its season at the end of every run, and the
# finalizer deletes the season's characters — so the bot rows are gone
# by the time run() returns. Capture them at the finalizer boundary
# (the last moment they exist) to pin the seed-time AP economy.
sub _capture_bots_at_finalize {
    my ($code) = @_;
    require MagicMountain::Service::SeasonFinalizer;
    my @bots;
    {
        no warnings 'redefine';
        my $orig = \&MagicMountain::Service::SeasonFinalizer::finalize;
        local *MagicMountain::Service::SeasonFinalizer::finalize = sub {
            my $self = shift;
            my $chars = $self->app->characters->find(sub { $_[0]->{is_bot} });
            @bots = @$chars;
            return $self->$orig(@_);
        };
        $code->();
    }
    return \@bots;
}

sub _run_sim {
    my %opts = @_;
    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;

    my $pf = "$data_dir/profiles.yml";
    write_file($pf, Dump(\@TEST_PROFILES));

    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');
    my $app = $t->app;
    $app->config->{bot_service_token} //= 'parity-test-token';

    my $outfile = "$data_dir/sim_transcript.jsonl";
    my $bots = _capture_bots_at_finalize(sub {
        my $cmd = MagicMountain::Command::simulate->new(app => $app);
        $cmd->run(
            '--count',   $opts{count} // 2,
            '--days',    $opts{days}  // 2,
            '--seed',    $opts{seed} // 42,
            '--output',  $outfile,
            '--profile', $pf,
        );
    });

    return ($app, _jsonl_events($outfile), $bots);
}

# ── HTTP side ──────────────────────────────────────────────────────────
# Season + human character (+ optional shed items) seeded as model
# preconditions, then the app boots against the same data dir.
sub _http_world {
    my (%opts) = @_;
    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;

    MagicMountain::Model::Season->new(file => "$data_dir/seasons.json")
        ->create(
            id => 's1', label => 'Parity', status => 'active',
            day => 1, length => 30,
            faction_state => {
                syndicate => {
                    influence => 5, artifacts_received => 0,
                    intake_by_trait => {}, daily_intake => 0,
                    days_since_purchase => 0, name => 'The Syndicate',
                },
            },
        )->save;

    my $accts = MagicMountain::Model::Account->new(file => "$data_dir/accounts.json");
    my $acct  = $accts->create(username => 'parity');
    $acct->save;

    my $chars = MagicMountain::Model::Character->new(file => "$data_dir/characters.json");
    my $char  = $chars->create(
        name              => 'parity',
        account_id        => $acct->getCol('id'),
        season_id         => 's1',
        score             => 0,
        scrap             => 0,
        action_points     => PARITY_AP,
        action_points_max => PARITY_AP,
        onboarding        => 15,
    );
    $char->save;

    if ($opts{shed_items}) {
        my $shed = MagicMountain::Model::ShedItem->new(file => "$data_dir/shed.json");
        for my $i (1 .. $opts{shed_items}) {
            $shed->create(
                char_id => $char->getCol('id'), artifact_id => 'test_cog',
                original_value => 10, decayed_value => 10,
                condition      => 'fresh', days_in_shed => 0,
                instability    => 0, stage => 'stable', push_count => 0,
                has_evolved    => 0, behaviors => ['thermal'],
                estimated_value_min => 8, estimated_value_max => 12,
            )->save;
        }
    }

    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');
    $t->post_ok('/sessions', json => { displayName => 'parity' })->status_is(200);
    my $csrf = $t->tx->res->json->{csrf_token};

    return ($t, { data_dir => $data_dir, csrf => $csrf, chars => $chars });
}

sub _post {
    my ($t, $route, $world, $body) = @_;
    my $headers = { 'X-CSRF-Token' => $world->{csrf} };
    $t->post_ok($route => $headers => (defined $body ? (json => $body) : ()))
        ->status_is(200);
    return $t->tx->res->json;
}

# Seed a pending choice event on the live prospecting activity, shaped
# exactly as Service::RandomEvents::draw emits choice events (same
# seeding as t/contract_actions.t).
sub _seed_choice_event {
    my ($t, $world) = @_;
    $t->app->characters->load;
    my ($char) = grep { $_->getCol('name') eq 'parity' }
        @{ $t->app->characters->find(sub { 1 }) };
    my $act = $t->app->prospecting->get($char->getCol('pending_activity_id'))
        or die "no live prospecting activity";
    $act->setCol('pending_event', {
        pool     => 'prospecting',
        event_id => 'parity_choice_event',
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
                },
            },
        ],
    });
    $act->save;
}

# ── 1. Sim AP economy (P2.1 regression gate) ───────────────────────────

subtest 'sim: bots run the production AP economy' => sub {
    my ($app, $events, $bots) = _run_sim(count => 2, days => 2, seed => 42);

    my $default_ap = $app->config->{default_action_points};
    ok($default_ap, 'config default_action_points present');

    # Run completed: sim_start first, sim_end last.
    is($events->[0]{type},    'sim_start', 'first event is sim_start');
    is($events->[-1]{type},   'sim_end',   'last event is sim_end');
    cmp_ok(scalar @$events, '>', 2, 'events were logged between the markers');

    # P2.1 gate: the sim seeds its bots from the config, not a literal.
    # (The historical bug — literal 15 vs config 20 — fails here: the
    # cap would be 15, not the config value.) Captured at the finalizer
    # boundary: the finalizer deletes the season's characters, so the
    # rows cannot be read after the run.
    is(scalar @$bots, 2, 'two bot characters');
    for my $bot (@$bots) {
        is($bot->getCol('action_points_max'), $default_ap,
            'bot ' . $bot->getCol('name') . ' seeded with the config AP cap');
    }

    # No event ever reports more AP than the production cap: the sim
    # cannot run a richer economy than production.
    my @bounded = grep { defined $_->{action_points} } @$events;
    ok(scalar @bounded, 'activity events carry AP stamps');
    for my $ev (@bounded) {
        cmp_ok($ev->{action_points}, '>=', 0,
            "$ev->{type}: AP never negative") or next;
        cmp_ok($ev->{action_points}, '<=', $default_ap,
            "$ev->{type}: AP never exceeds the config cap") or next;
    }

    # ap_cost stamps are sane (transitions-table costs, never negative).
    for my $ev (grep { defined $_->{ap_cost} } @$events) {
        cmp_ok($ev->{ap_cost}, '>=', 0, "$ev->{type}: ap_cost >= 0");
    }
};

# ── 2. HTTP vocabulary is a subset of the sim vocabulary ───────────────

subtest 'parity: HTTP prospecting events all appear in the sim' => sub {
    my ($app, $events, $bots) = _run_sim(count => 2, days => 3, seed => 99);

    my ($t, $world) = _http_world(shed_items => 1);

    # A full prospecting flow over HTTP: begin → push → stop.
    my $res = _post($t, '/prospecting/begin', $world);
    is($res->{result}, 'start', 'prospecting began (events suppressed in test mode)');
    my $begin_cost = $t->app->prospecting->ap_cost_for('begin');

    _post($t, '/prospecting/push', $world);
    _post($t, '/prospecting/stop', $world);

    # The HTTP path's event vocabulary for this flow.
    my $http_vocab = [qw(artifact_start push stop shed_entry)];

    # HTTP transcript: the flow produced its events, each stamped with
    # the AP economy (post-action AP + transitions-table ap_cost).
    # Filter to the human's events — the app-level transcript can carry
    # other characters' events (maintenance decay ticks etc.).
    my $http_events = _jsonl_events("$world->{data_dir}/transcript.jsonl");
    my ($me) = @{ $world->{chars}->find(sub { $_[0]->{name} eq 'parity' }) };
    my $me_id = $me->getCol('id');
    my %http_types = map { $_->{type} => $_ }
        grep { ($_->{char_id} // '') eq $me_id } @$http_events;
    for my $type (@$http_vocab) {
        ok($http_types{$type}, "HTTP transcript has $type");
    }

    my $start = $http_types{artifact_start};
    is($start->{action_points}, PARITY_AP - $begin_cost,
        'begin event AP == cap - begin cost');
    is($start->{ap_cost}, $begin_cost, 'begin event ap_cost from the transitions table');
    is($start->{is_bot}, 0, 'human event stamped is_bot=0');

    my $trans = $t->app->prospecting->transitions;
    is($http_types{push}->{ap_cost},
        (grep { $_->id eq 'push' } @{ $trans->{processing} })[0]->ap_cost,
        'push event ap_cost from the transitions table');
    for my $type (qw(push stop shed_entry)) {
        cmp_ok($http_types{$type}{action_points}, '>=', 0,
            "$type: AP stamp non-negative");
        cmp_ok($http_types{$type}{action_points}, '<=', PARITY_AP,
            "$type: AP stamp within the character cap");
    }

    # The sim produces the whole HTTP vocabulary — and more (the bots
    # also trade): the sim measures the same economy the HTTP path runs.
    my %sim_types;
    $sim_types{$_->{type}}++ for @$events;
    for my $type (@$http_vocab) {
        ok($sim_types{$type}, "sim transcript has $type too");
    }
    ok($sim_types{market_visit}, 'sim also exercises the market path');
    ok($sim_types{offer},        'sim also exercises selling');
};

# ── 3. Event resolution through the HTTP path ──────────────────────────

subtest 'parity: seeded choice event resolves and lands in the transcript' => sub {
    my ($t, $world) = _http_world();

    _post($t, '/prospecting/begin', $world);
    _seed_choice_event($t, $world);

    # The choices are presented over HTTP (the same view the sim's
    # routine consumes before calling resolve_event).
    $t->get_ok('/prospecting')->status_is(200);
    my $choices = $t->tx->res->json->{event}{choices};
    is(scalar @$choices, 2, 'two choices presented');

    my $res = _post($t, '/prospecting/resolve_event', $world,
        { choice_id => 'choice_a' });
    is($res->{result}, 'event_resolved', 'resolution accepted');
    is($res->{event}{choice_id}, 'choice_a', 'resolution echoes the choice');

    # The resolution is recorded: event_choice with the seeded ids,
    # stamped with the same AP economy fields as every activity event.
    my $http_events = _jsonl_events("$world->{data_dir}/transcript.jsonl");
    my ($me) = @{ $world->{chars}->find(sub { $_[0]->{name} eq 'parity' }) };
    my $me_id = $me->getCol('id');
    my ($choice_ev) = grep {
            $_->{type} eq 'event_choice' && ($_->{char_id} // '') eq $me_id
        } @$http_events;
    ok($choice_ev, 'event_choice logged');
    is($choice_ev->{event_id},  'parity_choice_event', 'event id matches');
    is($choice_ev->{choice_id}, 'choice_a',            'choice id matches');
    is($choice_ev->{is_bot}, 0, 'human event stamped is_bot=0');
    cmp_ok($choice_ev->{action_points}, '>=', 0, 'resolution AP stamp non-negative');

    # The expedition survives resolution (activity continues).
    $t->get_ok('/prospecting')->status_is(200);
    ok(!exists $t->tx->res->json->{event}, 'pending event cleared after resolution');
};

# ── 4. One economy across the daily cycle ──────────────────────────────

subtest 'parity: production maintenance resets AP to the character cap' => sub {
    my ($t, $world) = _http_world();

    # Burn AP below the cap through the HTTP path.
    _post($t, '/prospecting/begin', $world);
    my $begin_cost = $t->app->prospecting->ap_cost_for('begin');
    my $after = $t->app->characters->find(
        sub { $_[0]->{name} eq 'parity' }
    );
    is($after->[0]->getCol('action_points'), PARITY_AP - $begin_cost,
        'AP deducted through the HTTP path');

    # The production maintenance callback — the same one simulate
    # invokes between bot days — rolls the day over.
    my $maint = $t->app->maintenance;
    $maint->on_maintenance->($maint);

    my ($char) = @{ $t->app->characters->find(sub { $_[0]->{name} eq 'parity' }) };
    is($char->getCol('action_points'), PARITY_AP,
        'AP reset to the character cap, not the config default');
    is($char->getCol('action_points'), $char->getCol('action_points_max'),
        'reset follows the character cap');

    # The season actually advanced (the reset was a real cycle, not a no-op).
    my $season = $t->app->seasons->find(sub { $_[0]->{status} eq 'active' });
    is($season->[0]->getCol('day'), 2, 'maintenance advanced the day');
};

done_testing;