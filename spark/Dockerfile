# versions verifiees sur https://sedona.apache.org/latest/setup/maven-coordinates/
# et https://sedona.apache.org/latest/setup/platform/
FROM apache/spark:3.5.6-scala2.12-java11-python3-ubuntu

USER root

# Python 3.8 est fourni par l'image : compatible Sedona 1.9.1 (3.7 - 3.10).
RUN python3 -m pip install --no-cache-dir --upgrade "pip==24.0" \
 && python3 -m pip install --no-cache-dir \
      "apache-sedona==1.9.1" \
      "pandas==2.0.3" \
      "psycopg2-binary==2.9.10"

# JARs figes dans SPARK_HOME/jars : pas de resolution Maven au lancement.
ARG M2=https://repo1.maven.org/maven2
RUN curl -fsSL -o "$SPARK_HOME/jars/sedona-spark-shaded-3.5_2.12-1.9.1.jar" \
      "$M2/org/apache/sedona/sedona-spark-shaded-3.5_2.12/1.9.1/sedona-spark-shaded-3.5_2.12-1.9.1.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/geotools-wrapper-1.9.1-33.5.jar" \
      "$M2/org/datasyslab/geotools-wrapper/1.9.1-33.5/geotools-wrapper-1.9.1-33.5.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/spark-sql-kafka-0-10_2.12-3.5.6.jar" \
      "$M2/org/apache/spark/spark-sql-kafka-0-10_2.12/3.5.6/spark-sql-kafka-0-10_2.12-3.5.6.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/spark-token-provider-kafka-0-10_2.12-3.5.6.jar" \
      "$M2/org/apache/spark/spark-token-provider-kafka-0-10_2.12/3.5.6/spark-token-provider-kafka-0-10_2.12-3.5.6.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/kafka-clients-3.4.1.jar" \
      "$M2/org/apache/kafka/kafka-clients/3.4.1/kafka-clients-3.4.1.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/commons-pool2-2.11.1.jar" \
      "$M2/org/apache/commons/commons-pool2/2.11.1/commons-pool2-2.11.1.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/spark-tags_2.12-3.5.6.jar" \
      "$M2/org/apache/spark/spark-tags_2.12/3.5.6/spark-tags_2.12-3.5.6.jar" \
 && curl -fsSL -o "$SPARK_HOME/jars/postgresql-42.7.7.jar" \
      "$M2/org/postgresql/postgresql/42.7.7/postgresql-42.7.7.jar"

RUN mkdir -p /opt/spark/checkpoints && chown -R spark:spark /opt/spark/checkpoints

USER spark
WORKDIR /opt/job
