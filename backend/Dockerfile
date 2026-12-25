FROM eclipse-temurin:25-jre-alpine
WORKDIR /app
ENV TZ=Asia/Ho_Chi_Minh JAVA_TOOL_OPTIONS="-Duser.timezone=Asia/Ho_Chi_Minh -XX:MaxRAMPercentage=50 -XX:+ExitOnOutOfMemoryError"
COPY --chown=10001:10001 target/qros-backend-*.jar /app/app.jar
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["java","-jar","/app/app.jar"]
