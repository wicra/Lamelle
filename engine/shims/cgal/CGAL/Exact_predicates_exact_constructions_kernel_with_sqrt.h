// CGAL's exact square-root kernel needs LEDA or CORE, and CORE needs GMP, which we do not ship.
// libigl only mentions this kernel in unused `assign_scalar` overloads, so a kernel over exact
// rationals (no sqrt) is enough to compile it.
#ifndef CGAL_EXACT_PREDICATES_EXACT_CONSTRUCTIONS_KERNEL_WITH_SQRT_H
#define CGAL_EXACT_PREDICATES_EXACT_CONSTRUCTIONS_KERNEL_WITH_SQRT_H

#include <CGAL/Exact_rational.h>
#include <CGAL/Simple_cartesian.h>

namespace CGAL {
typedef Simple_cartesian<Exact_rational> Exact_predicates_exact_constructions_kernel_with_sqrt;
}

#endif
