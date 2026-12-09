use Modern::Perl;
use Test::More;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use_ok('MagicMountain::Service::SeasonRecap');
use_ok('MagicMountain::Model::SeasonRecord');

# ── Fakes ────────────────────────────────────────────────────────────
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

done_testing;