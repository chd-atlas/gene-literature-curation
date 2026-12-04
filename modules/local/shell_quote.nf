//
// Shell-quotes a value that came from the user: single quotes around it, each embedded single quote
// closed, escaped and reopened. Every process whose script puts a user-given string on a command line
// includes this one definition.
//
def sq(v) {
    return "'" + v.toString().replace("'", "'\\''") + "'"
}
