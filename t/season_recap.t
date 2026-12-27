use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Pre-seed an archived season + a season record for the player. The recap
# flow reads archived seasons and SeasonRecords (not the active season), and
# the first /game visit mints a fresh active season + character.
my ($t, $w) = TestWorld->create(
    username => 'alice',
    no_char  => 1,
    no_login => 1,   # the 'first visit' subtest performs the login
    season   => {
        id     => 's1', label => 'Season 1', status => 'archived',
        day    => 30, length => 30,
    },
);
my $player_id = $w->{account}->getCol('id');

$t->app->season_records->create(
    season_id   => 's1',
    player_id   => $player_id,
    final_score => 150,
    final_scrap => 75,
    rank        => 2,
    faction_standing_snapshot => { syndicate => 4, faculty => 1 },
    skills_snapshot          => { prospecting => 2, upcycling => 1, selling => 0 },
    story_highlights         => {
        total_sales            => 3,
        top_sale_value         => 60,
        top_sale_faction       => 'syndicate',
        factions_sold_to       => ['faculty', 'syndicate'],
        evolved_artifacts_sold => 1,
        top_faction            => 'syndicate',
        top_faction_influence  => 150,
        factions_competing     => 3,
    },
)->save;

subtest 'unauthenticated redirects to login' => sub {
    my $t2 = TestWorld->mojo_on($t->app);
    $t2->get_ok('/season/recap?_format=fragment')
      ->status_is(302)
      ->header_like(Location => qr{/login});
};

subtest 'login and game recap on first visit' => sub {
    $t->post_ok('/sessions', json => { displayName => 'alice' })->status_is(200);

    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1);

    $t->json_has('/season_recap', 'season_recap is present');
    $t->json_is('/season_recap/label' => 'Season 1', 'recap label correct');
    $t->json_is('/season_recap/final_score' => 150, 'recap score correct');
    $t->json_is('/season_recap/rank' => 2, 'recap rank correct');
    $t->json_has('/season_recap/highlights', 'recap has highlights');

    $t->json_has('/season', 'season is present');
    $t->json_is('/season/day' => 1, 'new season starts at day 1');
    $t->json_is('/season/total_days' => 30, 'new season default length');

    $t->json_has('/player', 'player is present');
    $t->json_is('/player/name' => 'alice', 'player name from account');
    $t->json_is('/player/score' => 0, 'fresh character score 0');
    $t->json_is('/player/scrap' => 0, 'fresh character scrap 0');
    $t->json_is('/player/action_points' => 20, 'fresh character full AP');
};

subtest 'second visit — recap gone' => sub {
    $t->get_ok('/game' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_hasnt('/season_recap', 'recap gone on second visit');
};

subtest '/season/recap fragment returns narrative sections' => sub {
    $t->get_ok('/season/recap?_format=fragment');
    $t->status_is(200);
    $t->content_like(qr/COMPANY CONFIDENTIAL/);
    $t->content_like(qr/PROSPECTBOY 3000/);
    $t->content_like(qr/MARKET HEALTH OVERVIEW/);
    $t->content_like(qr/AGENT IMPACT ANALYSIS/);
    $t->content_like(qr/PERSONAL ACCOMPLISHMENTS/);
    $t->content_like(qr/CENTRAL ARCHIVE/);
    $t->content_like(qr/>150</);
    $t->content_like(qr/>75</);
    $t->content_like(qr/>2</);
    $t->content_like(qr/The Syndicate/);
    $t->content_like(qr/The Faculty/);
};

subtest '/season/recap with specific season_id' => sub {
    $t->get_ok('/season/recap?season_id=s1&_format=fragment')
      ->status_is(200)
      ->content_like(qr/Season 1/);
};

subtest '/season/recap JSON endpoint' => sub {
    $t->get_ok('/season/recap')
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/sections')
      ->json_is('/final_score' => 150)
      ->json_has('/highlights');
};

subtest 'no archived seasons returns 204' => sub {
    # Fresh world with no seasons at all
    my ($t2) = TestWorld->create(username => 'lonely', no_season => 1, no_char => 1);
    $t2->get_ok('/season/recap')
      ->status_is(204);
};

subtest 'specific season_id with no player record returns 204' => sub {
    my ($t2) = TestWorld->create(
        username => 'norecord',
        no_char  => 1,
        season   => { id => 's_other', label => 'Other', status => 'archived', day => 1, length => 30 },
    );
    $t2->get_ok('/season/recap?season_id=s_other')
      ->status_is(204);
};

subtest 'rank band uses real player count (P1.2)' => sub {
    my ($t2, $w) = TestWorld->create(
        username => 'midpack',
        no_char  => 1,
        season   => { id => 's_big', label => 'Big Season', status => 'archived', day => 30, length => 30 },
    );
    $t2->app->season_records->create(
        season_id   => 's_big',
        player_id   => $w->{account}->getCol('id'),
        final_score => 90,
        final_scrap => 10,
        rank        => 6,
        faction_standing_snapshot => {},
        skills_snapshot          => {},
        story_highlights         => { players_competing => 8 },
    )->save;

    $t2->get_ok('/season/recap?_format=fragment');
    $t2->status_is(200);
    # 8 competitors, rank 6 => mid-pack. The old code hardcoded 5 players,
    # so rank 6 fell into the BELOW BASELINE band.
    $t2->content_like(qr/MEETS EXPECTATIONS/, 'rank 6 of 8 is mid-pack');
    $t2->content_unlike(qr/BELOW BASELINE/, 'rank 6 of 8 is not below baseline');
};

subtest 'legacy record without players_competing derives count from archive (P1.2)' => sub {
    my ($t2, $w) = TestWorld->create(
        username => 'vet',
        no_char  => 1,
        season   => { id => 's_leg', label => 'Legacy Season', status => 'archived', day => 30, length => 30 },
    );
    $t2->app->season_records->create(
        season_id   => 's_leg',
        player_id   => $w->{account}->getCol('id'),
        final_score => 40,
        final_scrap => 5,
        rank        => 1,
        faction_standing_snapshot => {},
        skills_snapshot          => {},
        # Pre-fix record: no players_competing in highlights, rank 1 of 1.
        story_highlights         => { total_sales => 0 },
    )->save;

    $t2->get_ok('/season/recap?_format=fragment');
    $t2->status_is(200);
    # Derived count = 1 archived record for this season => rank 1 is top.
    $t2->content_like(qr/TOP PERFORMER/, 'legacy record derives participant count');
};

subtest 'season archive on account tab' => sub {
    $t->get_ok('/account?_format=fragment')
      ->status_is(200)
      ->content_like(qr/SEASON ARCHIVE/)
      ->content_like(qr/Season 1/)
      ->content_like(qr/Complete/)
      ->content_like(qr/150/);
};

done_testing;
