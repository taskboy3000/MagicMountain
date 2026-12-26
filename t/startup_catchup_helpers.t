use Modern::Perl;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use MagicMountain::Model::Season;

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

use MagicMountain;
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

done_testing;