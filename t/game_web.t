use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Standard fixture: season day 5, player with score 42 / scrap 10 / AP 15.
sub world {
    my (%opts) = @_;
    return TestWorld->create(
        season => { day => 5 },
        char   => { score => 42, scrap => 10, ap => 15, ap_max => 15 },
        %opts,
    );
}

subtest 'JSON — returns full game state' => sub {
    my ($t) = world();

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/player')
      ->json_is('/player/name' => 'player')
      ->json_is('/player/score' => 42)
      ->json_is('/player/scrap' => 10)
      ->json_is('/player/action_points' => 15)
      ->json_is('/season/day' => 5)
      ->json_is('/season/total_days' => 30)
      ->json_has('/world_message')
      ->json_has('/factions')
      ->json_is('/prospecting' => undef)
      ->json_is('/market_visit' => undef)
      ->json_has('/shed');

    $t->json_has('/player/skills')
      ->json_is('/player/skills/prospecting' => 0)
      ->json_is('/player/skills/upcycling' => 0)
      ->json_is('/player/skills/selling' => 0);
};

subtest 'JSON — shows shed items' => sub {
    my ($t) = world(
        shed => [ {
            artifact_id => 'thermal_box_001',
            original_value => 20, decayed_value => 18,
            condition => 'fresh', days_in_shed => 1,
            instability => 3, stage => 'strained', push_count => 2,
            has_evolved => 0, behaviors => ['thermal'],
            estimated_value_min => 14, estimated_value_max => 22,
        } ],
    );
    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/shed/0/artifact_id' => 'thermal_box_001')
      ->json_is('/shed/0/condition' => 'fresh');
};

subtest 'JSON — shows prospecting resume when activity active' => sub {
    my ($t, $w) = world();
    my $char_id = $w->{char}->getCol('id');

    my $act = $t->app->prospecting->create(
        char_id => $char_id, phase => 'processing',
        artifact => { id => 'crystal_001', stage => 'strained', value => 30, signal => 'It hums.', intro => 'A faint glow.' },
    );
    $act->save;
    $w->{char}->setCol('pending_activity_id', $act->getCol('id'));
    $w->{char}->save;

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/prospecting/id' => 'crystal_001')
      ->json_is('/prospecting/stage' => 'strained');
};

subtest 'JSON — shows market resume when activity active' => sub {
    my ($t, $w) = world();
    my $char_id = $w->{char}->getCol('id');

    my $act = $t->app->market->create(
        char_id => $char_id, phase => 'negotiating',
        customer => {
            faction_id => 'syndicate', faction_name => 'The Syndicate',
            disposition => 'commercial_resale', irritation => 2,
            desired_behaviors => ['thermal'], base_multiplier => 1.1,
            irritation_threshold => 4, settle_chance => 0.15,
        },
    );
    $act->save;
    $w->{char}->setCol('pending_activity_id', $act->getCol('id'));
    $w->{char}->save;

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/market_visit/customer/faction_id' => 'syndicate')
      ->json_is('/market_visit/irritation' => 2);
};

subtest 'JSON — idle activity phase is not shown' => sub {
    my ($t, $w) = world();
    my $char_id = $w->{char}->getCol('id');

    my $act = $t->app->prospecting->create(char_id => $char_id, phase => 'idle');
    $act->save;
    $w->{char}->setCol('pending_activity_id', $act->getCol('id'));
    $w->{char}->save;

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/prospecting' => undef);
};

subtest 'HTML — renders successfully' => sub {
    my ($t) = world();
    $t->get_ok('/game')
      ->status_is(200)
      ->content_like(qr/ProspectBoy 3000/)
      ->content_like(qr/REGISTERED TO/);
};

subtest 'JSON — market activity idle phase is not shown' => sub {
    my ($t, $w) = world();
    my $char_id = $w->{char}->getCol('id');

    my $act = $t->app->market->create(char_id => $char_id, phase => 'idle');
    $act->save;
    $w->{char}->setCol('pending_activity_id', $act->getCol('id'));
    $w->{char}->save;

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/market_visit' => undef);
};

subtest 'JSON — season auto-creates with correct label' => sub {
    # No season or character pre-created — the Game controller auto-creates
    # the season and the login flow mints the fresh character.
    my ($t) = TestWorld->create(username => 'pioneer', no_season => 1, no_char => 1);

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_is('/season/label' => 'Season 1')
      ->json_is('/season/day' => 1)
      ->json_is('/season/total_days' => 30)
      ->json_has('/player');
};

subtest 'JSON — onboarding_notices for fresh character' => sub {
    my ($t) = TestWorld->create(username => 'rookie', no_char => 1);

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/onboarding_notices')
      ->json_is('/onboarding_notices' => [], 'fresh character has empty notices');
};

subtest 'JSON — onboarding_notices when scrap >= threshold' => sub {
    my ($t) = TestWorld->create(
        username => 'skillful',
        char     => {
            scrap => 100, ap => 15, ap_max => 15,
            cols  => { faction_sales => { syndicate => 3 } },
        },
    );

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/onboarding_notices')
      ->json_is('/onboarding_notices' => ['factions', 'skills', 'pvp'], 'factions+skills+intel notices when scrap >= 100 and sales >= 3');
};

subtest 'JSON — onboarding_notices absent on second load' => sub {
    my ($t) = TestWorld->create(username => 'twoload', no_char => 1);

    # First load — notices present
    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_has('/onboarding_notices');

    # Second load — notices empty (no state changed)
    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/onboarding_notices' => []);
};

subtest 'JSON — displays faction_sales' => sub {
    my ($t) = TestWorld->create(
        season => { day => 5 },
        char   => {
            score => 42, scrap => 10, ap => 15, ap_max => 15,
            cols  => { faction_sales => { syndicate => 3, faculty => 1 } },
        },
    );
    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/player/faction_sales/syndicate' => 3)
      ->json_is('/player/faction_sales/faculty' => 1);
};

done_testing;
