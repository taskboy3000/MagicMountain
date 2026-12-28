use Modern::Perl;
use Test2::V0;
use File::Temp qw(tempdir);
use File::Slurp qw(write_file);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use MagicMountain;
use MagicMountain::Model::Season;
use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::ShedItem;
use MagicMountain::Model::ArtifactDisposition;
use MagicMountain::Service::SeasonManager;

# Season lifecycle: creation (ensureActiveSeason / ensure_season /
# create-season CLI), numbering across archived seasons, catch-up on
# startup, and finalization (end_season CLI). Merged 2026-12-27 from
# end_season.t, season_numbering.t, create_season.t, and
# startup_catchup_helpers.t (plan 3.2) — same coverage, one file.

sub _app_with_bots {
    my $count = shift;
    my $dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dir;

    write_file("$dir/config.yml", <<"YAML");
bots:
  count: $count
  profiles:
  - id: stage_guard_opportunist
  - id: fixed_highest
  - id: instability_loyalist
YAML

    $ENV{MM_CFG_FILE} = "$dir/config.yml";
    my $t = TestEnv->create_app;
    return ($t->app, $dir);
}

subtest 'ensureActiveSeason with empty DB seeds bots' => sub {
    my ($app, $dir) = _app_with_bots(3);

    my $season = $app->active_season;
    ok $season, 'active season exists';
    is $season->getCol('day'), 1, 'day is 1';
    is $season->getCol('label'), 'Season 1', 'label is Season 1';

    $app->accounts->load;
    $app->characters->load;

    my @bot_chars = @{ $app->characters->find(sub {
        $_[0]->{is_bot} && $_[0]->{season_id} eq $season->getCol('id')
    }) };
    is scalar @bot_chars, 3, '3 bot characters created by ensureActiveSeason';

    my $accts = $app->accounts->all;
    cmp_ok scalar(keys %$accts), '>=', 3, 'bot accounts exist';
};

subtest 'ensureActiveSeason uses correct label with archived seasons' => sub {
    my $dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dir;
    write_file("$dir/config.yml", "bots:\n  count: 0\n");
    $ENV{MM_CFG_FILE} = "$dir/config.yml";

    my $sm = MagicMountain::Model::Season->new(file => "$dir/seasons.json");
    for my $i (1 .. 2) {
        $sm->create(
            id     => "s$i",
            label  => "Season $i",
            status => 'archived',
            day    => 30,
            length => 30,
        )->save;
    }

    my $t = TestEnv->create_app;
    my $app = $t->app;

    my $season = $app->active_season;
    ok $season, 'active season exists';
    is $season->getCol('label'), 'Season 3', 'label is Season 3 (max+1, not hardcoded 1)';
    is $season->getCol('day'), 1, 'day is 1';
};

subtest 'catch_up_maintenance advances day without off-by-one' => sub {
    my $dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dir;
    write_file("$dir/config.yml", "bots:\n  count: 0\n");
    $ENV{MM_CFG_FILE} = "$dir/config.yml";

    my $now = CORE::time;
    my $sm = MagicMountain::Model::Season->new(file => "$dir/seasons.json");
    $sm->create(
        id               => 's1',
        label            => 'Season 1',
        status           => 'active',
        day              => 23,
        length           => 30,
        last_maintenance => $now,
    )->save;

    my $t = TestEnv->create_app;
    my $app = $t->app;
    my $maint = $app->maintenance;

    # Override clock for deterministic boundary calculation
    $maint->clock(sub { $now });

    my $boundary = $maint->recent_maintenance_boundary;

    # Set last_maintenance to exactly 1 day before boundary
    my $season = $app->active_season;
    $season->setCol('last_maintenance', $boundary - 86400);
    $season->save;

    # Re-run catch-up (startup already ran it with last_maintenance=now, no-op)
    $app->daily_maintenance->catch_up_missed_cycles;

    $app->seasons->load;
    $season = $app->seasons->get('s1');

    # Off-by-one bug: 23 + int(86400/86400) + 1 = 25
    # Correct:        23 + int(86400/86400)     = 24
    is $season->getCol('day'), 24, 'day advanced by exactly 1 (no off-by-one)';
};

subtest 'seed_bots creates correct number of bot characters' => sub {
    my ($app, $dir) = _app_with_bots(0);

    $app->config->{bots} = {
        count    => 2,
        profiles => [
            { id => 'stage_guard_opportunist' },
            { id => 'fixed_highest' },
        ],
    };

    my $season = $app->active_season;
    MagicMountain::Service::SeasonManager->new(app => $app)->seed_bots($season);

    $app->accounts->load;
    $app->characters->load;

    my @bots = @{ $app->characters->find(sub {
        $_[0]->{is_bot} && $_[0]->{season_id} eq $season->getCol('id')
    }) };
    is scalar @bots, 2, '2 bot characters created by seed_bots';

    my $accts = $app->accounts->all;
    cmp_ok scalar(keys %$accts), '>=', 2, 'bot accounts exist';
};

subtest 'SeasonManager::ensure_season creates season with bots and player character' => sub {
    my $dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dir;

    write_file("$dir/config.yml", <<'YAML');
bots:
  count: 2
  profiles:
  - id: stage_guard_opportunist
  - id: fixed_highest
YAML
    $ENV{MM_CFG_FILE} = "$dir/config.yml";

    my $t = TestEnv->create_app;
    my $app = $t->app;

    # Create a player account
    $app->accounts->load;
    my $acct_model = $app->accounts->create(username => 'player');
    $acct_model->save;

    # Archive the active season that startup created
    my $existing = $app->active_season;
    if ($existing) {
        $existing->setCol('status', 'archived');
        $existing->save;
    }

    # Call ensure_season — it should create a new season with bots
    my ($season, $recap) = MagicMountain::Service::SeasonManager->new(app => $app)
        ->ensure_season($acct_model->getCol('id'));

    ok $season, 'ensure_season returned a season';
    is $season->getCol('day'), 1, 'day is 1';

    # Bots exist
    $app->characters->load;
    my @bots = @{ $app->characters->find(sub {
        $_[0]->{is_bot} && $_[0]->{season_id} eq $season->getCol('id')
    }) };
    is scalar @bots, 2, '2 bot characters created by ensure_season';
};

subtest 'ensureActiveSeason skips existing labels after gap' => sub {
    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;
    $ENV{MM_SKIP_SEASON_CHECK} = 1;

    my $season_obj = MagicMountain::Model::Season->new(file => "$data_dir/seasons.json");

    # Create 5 archived seasons (simulating Seasons 1-5 all finalized)
    for my $i (1 .. 5) {
        $season_obj->create(
            id     => "s$i",
            label  => "Season $i",
            status => 'archived',
            day    => 30,
            length => 30,
        )->save;
    }

    my $app = MagicMountain->new;
    $app->startup;

    $app->ensureActiveSeason;
    $app->seasons->load;
    my $active = $app->active_season;
    ok($active, 'ensureActiveSeason created an active season');
    is($active->getCol('label'), 'Season 6', 'label is max+1, not count-based duplicate');

    # Idempotence: a second call must not mint another season.
    $app->ensureActiveSeason;
    my $all = $app->seasons->all;
    my @active = grep { $_->{status} eq 'active' } values %$all;
    is(scalar @active, 1, 'only one active season after second call');
    is($active[0]->{label}, 'Season 6', 'label unchanged on second call');
};

subtest 'create-season --force archives the old season and seeds bots' => sub {
    my $dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dir;

    write_file("$dir/config.yml", <<'YAML');
bots:
  count: 2
  profiles:
  - id: stage_guard_opportunist
  - id: fixed_highest
YAML
    $ENV{MM_CFG_FILE} = "$dir/config.yml";

    # Seed an existing active season before running create-season --force
    MagicMountain::Model::Season->new(file => "$dir/seasons.json")
        ->create(id => 's1', label => 'Season 1', status => 'active', day => 15, length => 30,
            faction_state => {
                syndicate => { name => 'Syndicate', influence => 10, artifacts_received => 0,
                    intake_by_trait => {}, daily_intake => 0, days_since_purchase => 0 },
            },
        )->save;

    my $t = TestEnv->create_app;
    my $app = $t->app;

    $app->commands->run('create-season', '--force');

    $app->seasons->load;
    $app->accounts->load;
    $app->characters->load;

    # Old season archived
    my $old = $app->seasons->get('s1');
    is $old->getCol('status'), 'archived', 'previous season archived';

    # New season created
    my $season = $app->active_season;
    ok $season, 'new active season exists';
    is $season->getCol('day'), 1, 'day is 1';
    is $season->getCol('label'), 'Season 2', 'label auto-increments to Season 2';

    my @bots = @{ $app->characters->find(sub { $_[0]->{is_bot} }) };
    is scalar @bots, 2, '2 bot characters created';

    my $accts = $app->accounts->all;
    cmp_ok scalar(keys %$accts), '>=', 2, 'bot accounts exist';
};

subtest 'startup survives catch-up maintenance with stale last_maintenance' => sub {
    # Regression guard: startup must register the content helpers BEFORE running
    # catch-up maintenance. The catch-up path reaches Service::Dominance::profiles,
    # which calls $app->factions_data. Mojolicious helpers are not methods on the
    # app object until registered, so when helpers were registered after the
    # catch-up call, booting with missed maintenance cycles died with
    # "Can't locate object method factions_data" and the listener never started.

    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;

    # Active season, day 5 of 30, last maintenance 3 days stale so catch-up fires,
    # and two ranked factions so calculate_climate reaches the profiles accessor.
    MagicMountain::Model::Season->new(file => "$data_dir/seasons.json")
        ->create(
            id               => 's1',
            label            => 'Test',
            status           => 'active',
            day              => 5,
            length           => 30,
            last_maintenance => CORE::time - 3 * 86400,
            faction_state    => {
                syndicate => { influence => 50 },
                purifiers => { influence => 30 },
            },
        )->save;

    my $app = MagicMountain->new;

    my $booted = eval { $app->startup; 1 };
    ok($booted, 'startup survives catch-up maintenance with stale last_maintenance')
        or diag $@;

    SKIP: {
        skip 'startup failed', 3 unless $booted;

        my $season = $app->active_season;
        ok($season, 'active season present after startup');
        ok($season->getCol('day') > 5,
            'catch-up ran the daily cycle (day advanced past 5)');

        my $factions = eval { $app->factions_data };
        ok(!$@ && ref $factions eq 'ARRAY' && @$factions,
            'app->factions_data resolvable at app level after startup');
    }
};

subtest 'end_season: season with zero characters' => sub {
    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;
    $ENV{MM_SKIP_SEASON_CHECK} = 1;
    MagicMountain::Model::Season->new(file => "$data_dir/seasons.json")
        ->create(id => 's1', label => 'Test', status => 'active', day => 15, length => 30)->save;

    my $app = MagicMountain->new;
    $app->startup;
    $app->commands->run('end_season');
    $app->seasons->load;
    is($app->seasons->get('s1')->getCol('status'), 'archived', 'empty season archived');
};

subtest 'end_season: full finalization archives, clears, and records' => sub {
    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;
    $ENV{MM_SKIP_SEASON_CHECK} = 1;

    my $season_obj = MagicMountain::Model::Season->new(file => "$data_dir/seasons.json");
    $season_obj->create(id => 's1', label => 'Test', status => 'active', day => 15, length => 30,
        faction_state => {
            syndicate => { name => 'The Syndicate', influence => 60, artifacts_received => 1, intake_by_trait => { thermal => 1 } },
            faculty   => { name => 'The Faculty',   influence => 0,  artifacts_received => 0, intake_by_trait => {} },
        },
    )->save;

    my $chars = MagicMountain::Model::Character->new(file => "$data_dir/characters.json");
    my $alice = $chars->create(name => 'alice', account_id => 'a1', season_id => 's1',
        score => 100, scrap => 50, action_points => 5, action_points_max => 15,
        skill_prospecting => 2, skill_upcycling => 1, skill_selling => 0,
        standing => { syndicate => 3, faculty => 1 },
        faction_sales => { syndicate => 2, faculty => 1 },
    );
    $alice->save;

    my $bob = $chars->create(name => 'bob', account_id => 'a2', season_id => 's1',
        score => 200, scrap => 30, action_points => 10, action_points_max => 15,
        skill_prospecting => 1, skill_upcycling => 0, skill_selling => 2,
        standing => { syndicate => 5 },
        faction_sales => { syndicate => 3 },
    );
    $bob->save;

    my $shed = MagicMountain::Model::ShedItem->new(file => "$data_dir/shed.json");
    $shed->create(
        char_id => $alice->getCol('id'),
        artifact_id => 'thermal_box_001', original_value => 20, decayed_value => 15,
        condition => 'settling', days_in_shed => 3, instability => 8, stage => 'strained',
        push_count => 3, has_evolved => 0, behaviors => ['thermal'],
        estimated_value_min => 12, estimated_value_max => 18,
    )->save;

    my $disc = MagicMountain::Model::ArtifactDisposition->new(file => "$data_dir/dispositions.json");
    $disc->create(
        season_id => 's1', player_id => $alice->getCol('account_id'),
        faction_id => 'syndicate', season_day => 10, value_awarded => 60,
        artifact_snapshot => { artifact_id => 'void_core_001', has_evolved => 1 },
        standing_delta => 2, influence_delta => 60, narrative_hooks => {},
    )->save;

    my $app = MagicMountain->new;
    $app->startup;

    $app->commands->run('end_season');

    # Verify season is archived
    $app->seasons->load;
    my $season = $app->seasons->get('s1');
    is($season->getCol('status'), 'archived', 'season status -> archived');
    ok(!defined $season->getCol('faction_state'), 'faction_state cleared');

    # Verify characters deleted
    $app->characters->load;
    my $remaining = $app->characters->find(sub { $_[0]->{season_id} eq 's1' });
    is(scalar @$remaining, 0, 'all season characters deleted');

    # Verify shed empty
    $app->shed->load;
    is(scalar keys %{ $app->shed->table }, 0, 'shed emptied');

    # Verify SeasonRecords created
    $app->season_records->load;
    my $records = $app->season_records->find(sub { $_[0]->{season_id} eq 's1' });
    is(scalar @$records, 2, 'two season records created');

    my ($alice_rec) = grep { $_->getCol('final_score') == 103 } @$records;
    my ($bob_rec)   = grep { $_->getCol('final_score') == 200 } @$records;
    ok($alice_rec, 'alice record found');
    ok($bob_rec, 'bob record found');

    is($bob_rec->getCol('rank'), 1, 'bob ranked 1 (score 200)');
    is($alice_rec->getCol('rank'), 2, 'alice ranked 2 (score 100)');
    is($alice_rec->getCol('final_scrap'), 53, 'alice scrap preserved (50 + 3 clearance)');
    is($alice_rec->getCol('skills_snapshot')->{prospecting}, 2, 'alice skill preserved');
    is($alice_rec->getCol('faction_standing_snapshot')->{syndicate}, 3, 'alice standing preserved');

    my $hl = $alice_rec->getCol('story_highlights');
    is($hl->{players_competing}, 2, 'highlights: 2 players competing');
    is($bob_rec->getCol('story_highlights')->{players_competing}, 2,
        'highlights: players_competing recorded for every player');
    is($hl->{total_sales}, 1, 'highlights: 1 sale');
    is($hl->{top_sale_value}, 60, 'highlights: top value 60');
    is($hl->{evolved_artifacts_sold}, 1, 'highlights: 1 evolved');
    is($hl->{top_faction}, 'syndicate', 'highlights: top faction');
    is($hl->{top_faction_influence}, 60, 'highlights: top faction influence');
    is($hl->{factions_competing}, 2, 'highlights: 2 factions competing');
    is($hl->{clearance_bonus}, 3, 'highlights: clearance bonus 3');
};

done_testing;