"""Compatibility for older server entry points that still call the retired picker."""


def route(server, body, sess):
    return None, None
