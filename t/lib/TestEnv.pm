package TestEnv;
use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::Mojo;

# Ensure test mode is active before any app code loads.
# Using = (not ||=) so that building the app in any mode other
# than 'test' from within the test suite is impossible.
BEGIN { $ENV{MOJO_MODE} = 'test' }

# Force the Poll reactor: Mojo::Reactor::EV was the source of nondeterministic
# races in GitHub Actions (see docs/review/02b). Poll is deterministic and the
# full suite passes with it. If a test fails nondeterministically, triage the
# real cause — do not re-skip on CI.
BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

# Test runs stay quiet: model save/load debug spam drowns real output.
# MM_LOG_LEVEL is honored by MagicMountain.pm; = (not //=) matches the
# MOJO_MODE/MOJO_REACTOR policy above.
BEGIN { $ENV{MM_LOG_LEVEL} = 'warn' }

# Fixed seed for reproducible random sequences across test runs.
# Individual tests may override this locally with local $ENV{MM_RAND_SEED}.
BEGIN { $ENV{MM_RAND_SEED} //= '42' }

sub create_app {
    my $t = Test::Mojo->new('MagicMountain');
    $t->ua->on(start => sub {
        my ($ua, $tx) = @_;
        my $ct = $tx->req->headers->content_type // '';
        $tx->req->headers->accept('application/json') if $ct eq 'application/json';
    });
    return $t;
}

sub import {
    my $class = shift;
    my %args  = @_;

    if (!$ENV{MM_DATA_DIR}) {
        $ENV{MM_DATA_DIR} = tempdir(CLEANUP => 1);
    }
}

1;
