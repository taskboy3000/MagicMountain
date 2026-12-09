package MagicMountain::Action;
use Mojo::Base -base, '-signatures';
use overload q("") => sub { shift->id }, fallback => 1;

# One entry in an activity's transitions table: the action's identity and
# its AP cost. The table is the single source of truth for "what can be
# done in this phase, and at what cost" — Activity::action_for /
# ap_cost_for / check_ap and every read-side availability check
# (navigation, idle screen, suggestions) derive from here. Never
# hardcode an AP threshold that duplicates an ap_cost declared here.
#
# The q("") overload is load-bearing: Activity::dispatch matches actions
# by string comparison ($action eq $name), so an id is REQUIRED — an
# Action without one would stringify to '' and silently match.
#
# The former requirements/executor/logger/description fields were never
# wired to anything and are retired (P2.2, docs/review/ACTION_ITEMS.md).
# If eligibility rules are ever needed, design them deliberately —
# do not resurrect dead fields.

has 'id';
has 'ap_cost' => 0;

1;