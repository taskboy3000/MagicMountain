use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

use_ok('MagicMountain::Service::SeasonRecap');
use_ok('MagicMountain::Model::SeasonRecord');

# Season recap coverage, merged 2026-12-27 from service_season_recap.t
# (plan 3.2): fake-based Service::SeasonRecap unit tests first, then the
# end-to-end web flow against a pre-seeded archived season.

# ── Service unit tests (fakes, no app) ───────────────────────────────
{
    package FakeRecords;
    sub new { my ($class, @rows) = @_; bless { rows => [@rows] }, $class }
    sub find {
        my ($self, $code) = @_;
        return [ grep { $code->($_) } @{ $self->{rows} } ];
    }
}
{
    package FakeApp;
    sub new { my ($class, %args) = @_; bless { %args }, $class }
    sub season_records { $_[0]->{season_records} }
}

sub make_record {
    my (%cols) = @_;
    my $rec = MagicMountain::Model::SeasonRecord->new(file => '/dev/null');
    $rec->setCol($_, $cols{$_}) for keys %cols;
    return $rec;
}

my @factions = (
    { id => 'alpha', name => 'Alpha Faction', icon => 'alpha.svg' },
    { id => 'beta',  name => 'Beta Faction',  icon => 'beta.svg' },
    { id => 'gamma', name => 'Gamma Faction', icon => 'gamma.svg' },
);

my %valid_variants = map { $_ => 1 } qw(alliance war frustration merger stalemate);

# ── Dominated market: faction events generated, logger fired ─────────
subtest 'dominated market generates faction events' => sub {
    my $rec = make_record(
        rank => 2,
        faction_standing_snapshot => { alpha => 5, beta => 3 },
        story_highlights => {
            top_faction          => 'alpha',
            top_faction_influence => 42,
            factions_competing   => 3,
            total_sales          => 7,
            top_sale_value       => 120,
            top_sale_faction     => 'beta',
            evolved_artifacts_sold => 2,
            clearance_bonus      => 15,
            players_competing    => 4,
        },
    );

    my @logged;
    my $svc = MagicMountain::Service::SeasonRecap->new(
        app => FakeApp->new(season_records => FakeRecords->new()),
    );
    my ($sections, $rows) = $svc->build_report(
        $rec, factions => \@factions, logger => sub { push @logged, $_[0] },
    );

    is $sections->[0]{id}, 'header', 'header first';

    my ($market) = grep { $_->{id} eq 'market' } @$sections;
    ok $market, 'market section present';
    is $market->{variant}, 'dominated', 'dominated variant';
    is $market->{data}{top_faction}, 'Alpha Faction', 'top faction resolved by name';
    is $market->{data}{influence}, 42, 'influence carried';
    is $market->{data}{competing}, 3, 'competing carried';

    my @events = grep { $_->{id} eq 'faction_event' } @$sections;
    ok(scalar @events >= 1 && scalar @events <= 2, 'one or two faction events');
    my %event_names = ('Beta Faction' => 1, 'Gamma Faction' => 1);
    for my $evt (@events) {
        ok $valid_variants{ $evt->{variant} // '' }, "valid event variant ($evt->{variant})";
        ok exists $evt->{data}{faction_a} && exists $evt->{data}{faction_b},
            'event carries both factions';
        ok $event_names{ $evt->{data}{faction_a} // '' },
            'faction_a is a non-top faction resolved to its display name';
        ok $event_names{ $evt->{data}{faction_b} // '' },
            'faction_b is a non-top faction resolved to its display name';
        isnt $evt->{data}{faction_a}, $evt->{data}{faction_b},
            'event pairs two different factions';
    }

    my ($rank) = grep { $_->{id} eq 'rank' } @$sections;
    ok $rank, 'rank section present';
    is $rank->{variant}, 'mid', 'rank 2 of 4 competing is mid';

    my ($sales)  = grep { $_->{id} eq 'total_sales' } @$sections;
    my ($best)   = grep { $_->{id} eq 'best_sale' } @$sections;
    my ($evolved)= grep { $_->{id} eq 'evolved_artifacts' } @$sections;
    my ($clear)  = grep { $_->{id} eq 'clearance' } @$sections;
    ok $sales && $sales->{data}{count} == 7, 'total_sales section';
    ok $best && $best->{data}{value} == 120
        && $best->{data}{faction} eq 'Beta Faction', 'best_sale section';
    ok $evolved && $evolved->{data}{count} == 2, 'evolved_artifacts section';
    ok $clear && $clear->{data}{bonus} == 15, 'clearance section';

    is $sections->[-1]{id}, 'closing', 'closing last';

    my ($impact) = grep { $_->{id} eq 'agent_impact' } @$sections;
    ok $impact, 'agent_impact section';
    is $impact->{variant}, 'significant', '7 sales is significant';
    like $impact->{data}{standing_summary}, qr/Alpha Faction \(\+5\)/, 'standing summary names factions';

    is scalar @$rows, 2, 'standing rows for two factions';
    is $rows->[0]{name}, 'Alpha Faction', 'row names resolved';
    is $rows->[0]{icon}, 'images/alpha.svg', 'row icon path built';

    my @sections_logged = grep { ($_->{type} // '') eq 'report_section' } @logged;
    ok scalar @sections_logged >= 5, 'logger fired per section';
    ok((grep { ($_->{section} // '') eq 'faction_event' } @sections_logged) == scalar @events,
        'logger fired once per faction event');
};

# ── Fragmented market: no top faction ────────────────────────────────
subtest 'fragmented market carries full data contract' => sub {
    my $rec = make_record(
        rank => 1,
        faction_standing_snapshot => {},
        story_highlights => { factions_competing => 2 },
    );
    my $svc = MagicMountain::Service::SeasonRecap->new(
        app => FakeApp->new(season_records => FakeRecords->new()),
    );
    my ($sections) = $svc->build_report($rec, factions => \@factions);

    my ($market) = grep { $_->{id} eq 'market' } @$sections;
    is $market->{variant}, 'fragmented', 'fragmented variant';
    is $market->{data}{top_faction}, '', 'top_faction empty string';
    is $market->{data}{influence}, 0, 'influence zero';
    is $market->{data}{competing}, 2, 'competing carried';

    my @events = grep { $_->{id} eq 'faction_event' } @$sections;
    is scalar @events, 0, 'no faction events without a top faction';

    my ($rank) = grep { $_->{id} eq 'rank' } @$sections;
    is $rank->{variant}, 'top', 'rank 1 is top';
};

# ── Rank band fallback: players_competing from archived record count ─
subtest 'rank band falls back to archived record count' => sub {
    my $rec = make_record(
        season_id => 'season-9',
        rank      => 3,
        story_highlights => {},
    );
    my $records = FakeRecords->new(
        { season_id => 'season-9' },
        { season_id => 'season-9' },
        { season_id => 'season-9' },
        { season_id => 'other-season' },
    );
    my $svc = MagicMountain::Service::SeasonRecap->new(app => FakeApp->new(season_records => $records));
    my ($sections) = $svc->build_report($rec, factions => \@factions);

    my ($rank) = grep { $_->{id} eq 'rank' } @$sections;
    is $rank->{variant}, 'mid', 'rank 3 of 3 archived players is mid';
};

subtest 'rank beyond competing players is low' => sub {
    my $rec = make_record(
        rank => 9,
        story_highlights => { players_competing => 4 },
    );
    my $svc = MagicMountain::Service::SeasonRecap->new(
        app => FakeApp->new(season_records => FakeRecords->new()),
    );
    my ($sections) = $svc->build_report($rec, factions => \@factions);
    my ($rank) = grep { $_->{id} eq 'rank' } @$sections;
    is $rank->{variant}, 'low', 'rank 9 of 4 is low';
};

# ── No logger: still builds ──────────────────────────────────────────
subtest 'builds without a logger' => sub {
    my $rec = make_record(
        rank => 1,
        faction_standing_snapshot => { beta => 2 },
        story_highlights => { total_sales => 1 },
    );
    my $svc = MagicMountain::Service::SeasonRecap->new(
        app => FakeApp->new(season_records => FakeRecords->new()),
    );
    my ($sections) = $svc->build_report($rec, factions => \@factions);
    ok scalar @$sections >= 3, 'sections built';
    my ($impact) = grep { $_->{id} eq 'agent_impact' } @$sections;
    is $impact->{variant}, 'moderate', '1 sale is moderate';
};

# ── Web flow: recap through /game, fragments, and JSON ───────────────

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
