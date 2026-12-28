use Modern::Perl;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use Test::More;

use_ok 'MagicMountain::Service::PawnCalculator';

my $calc = MagicMountain::Service::PawnCalculator->new(app => undef);

# premium_multiplier returns one of four discrete values
my %seen;
for (1 .. 100) {
    my $v = $calc->premium_multiplier;
    ok($v == 2.0 || $v == 2.5 || $v == 3.0 || $v == 3.5, "premium_multiplier returns valid value ($v)")
        or diag "got $v";
    $seen{$v}++;
}
ok(scalar keys %seen >= 2, 'premium_multiplier hits at least 2 different values in 100 rolls');

# seizure_chance formula
is($calc->seizure_chance(0),   0.05, 'seizure_chance at value=0');
is($calc->seizure_chance(100), 0.20, 'seizure_chance at value=100');
is($calc->seizure_chance(200), 0.35, 'seizure_chance at value=200');
is($calc->seizure_chance(999), 0.35, 'seizure_chance caps at 0.35');

# apply_smuggling: skill_smuggling reduces the seizure chance by 0.05 per
# skill point, floored at 0.02 (a pawn is never seizure-free). Added for
# plan 3.4: the mutation catalog's floor-removal probe survived until
# this existed.
{
    package FakeChar;
    sub new { my ($class, %cols) = @_; bless { %cols }, $class }
    sub getCol { my ($self, $col) = @_; $self->{$col} }
}

is($calc->apply_smuggling(FakeChar->new(skill_smuggling => 0), 0.20), 0.20,
    'smuggling 0: chance unchanged');
is($calc->apply_smuggling(FakeChar->new(skill_smuggling => 2), 0.20), 0.10,
    'smuggling 2: -0.10');
is($calc->apply_smuggling(FakeChar->new(skill_smuggling => 4), 0.20), 0.02,
    'smuggling 4: reduction exceeds chance, floored at 0.02');
is($calc->apply_smuggling(FakeChar->new(skill_smuggling => 10), 0.05), 0.02,
    'smuggling 10 from a low chance: floor still binds');
is($calc->apply_smuggling(FakeChar->new(), 0.20), 0.20,
    'missing skill_smuggling column treated as 0');

done_testing;
