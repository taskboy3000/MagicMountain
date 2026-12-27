use Modern::Perl;
use Test::More;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# ── TestWorld builder regression (plan_test_bed_confidence.md 3.1) ────
# The builder is the fixture seam for every migrated web test; this file
# pins its contract directly (options, return shape, login/csrf capture,
# shed overrides, rivals, second agent, no_login) so a builder break
# fails here with a clear message instead of 40 confusing downstream
# failures.

# Smoke: full world with shed items + rival + t2.
my ($t, $w) = TestWorld->create(
    username   => 'smoke',
    shed_items => 2,
    rival      => 1,
    t2         => 1,
);
isa_ok($t, 'Test::Mojo');
ok($w->{csrf}, 'csrf captured');
ok($w->{t2}, 'second agent built');

$t->get_ok('/game' => { Accept => 'application/json' })->status_is(200);
is($t->tx->res->json->{ok}, 1, 'game ok');
is($t->tx->res->json->{player}{name}, 'smoke', 'player name');

$t->app->shed->load;
is(scalar @{ $t->app->shed->find(sub { 1 }) }, 2, 'two shed items');

$t->app->characters->load;
my @chars = @{ $t->app->characters->find(sub { 1 }) };
is(scalar @chars, 2, 'player + rival');
my ($rival) = grep { $_->getCol('name') eq 'rival' } @chars;
is($rival->getCol('score'), 100, 'rival ranked above');

# Write path with the captured csrf.
$t->post_ok('/prospecting/begin' => { 'X-CSRF-Token' => $w->{csrf} })->status_is(200);
is($t->tx->res->json->{result}, 'start', 'prospecting began');

# Explicit shed list overrides defaults.
my ($t2, $w2) = TestWorld->create(
    username => 'custom',
    shed     => [ { artifact_id => 'test_cog', original_value => 10,
                    decayed_value => 10, estimated_value_min => 8,
                    estimated_value_max => 12 } ],
);
$t2->app->shed->load;
my ($item) = @{ $t2->app->shed->find(sub { 1 }) };
is($item->getCol('artifact_id'), 'test_cog', 'explicit item wins');
is($item->getCol('estimated_value_min'), 8, 'override min applied');
is($item->getCol('behaviors')->[0], 'thermal', 'default behaviors survive');

# no_login world.
my ($t3, $w3) = TestWorld->create(username => 'anon', no_login => 1);
is($w3->{csrf}, '', 'no csrf without login');
$t3->get_ok('/game' => { Accept => 'application/json' })->status_is(401);

done_testing;